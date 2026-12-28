module Interop

import Data.String
import public Language.Reflection
import System
import System.Concurrency
import System.File

record Pipes where
  constructor MkPipes
  calls : File
  replies : File
  lock : Mutex

-- exitWith throws nothing, so no code of the student's runs after it.
stop : ExitCode -> IO a
stop code = do
  ignore (fflush stdout)
  exitWith code

send : Pipes -> String -> Int -> List String -> IO String
send pipes name line args = do
  ignore (fPutStrLn pipes.calls (joinBy "\t" (name :: show line :: args)))
  fflush pipes.calls
  Right reply <- fGetLine pipes.replies
    | Left _ => stop (ExitFailure 1)
  case break (== '\t') (trim reply) of
    ("ok", value) => pure (substr 1 (length value) value)
    ("done", _) => stop ExitSuccess
    _ => stop (ExitFailure 1)

openPipe : String -> System.File.Mode.Mode -> IO File
openPipe variable mode = do
  Just path <- getEnv variable
    | Nothing => die "\{variable} is not set."
  Right file <- openFile path mode
    | Left error => die "\{path}: \{show error}"
  pure file

-- Idris runs nothing when a module loads, so the pipes open on the first call.
-- A top-level value with no arguments is worked out once, so they open only once.
pipes : Pipes
pipes = unsafePerformIO $ do
  calls <- openPipe "INTEROP_CALLS" WriteTruncate
  replies <- openPipe "INTEROP_REPLIES" Read
  connected <- MkPipes calls replies <$> makeMutex
  ignore (send connected "program_started" 0 [])
  pure connected

||| Sends a call and returns the reply's value.
export
exec : String -> Int -> List String -> IO String
exec name line args = do
  mutexAcquire pipes.lock
  value <- send pipes name line args
  mutexRelease pipes.lock
  pure value

||| Sends an event, which gets no reply.
||| The first event connects, so program_started comes before every event.
export
event : List String -> IO ()
event fields = do
  mutexAcquire pipes.lock
  ignore (fPutStrLn pipes.calls (joinBy "\t" fields))
  ignore (fflush pipes.calls)
  mutexRelease pipes.lock

public export
lineOf : FC -> Int
lineOf (MkFC _ (line, _) _) = line + 1
lineOf (MkVirtualFC _ (line, _) _) = line + 1
lineOf EmptyFC = 0

||| The body of each of a world's macros.
||| A macro runs where the student's code names it, so getFC is that place.
||| It becomes a call to the given function, with the line as its first argument.
public export
atLine : Name -> Elab a
atLine function = do
  fc <- getFC
  check (IApp fc (IVar fc function) (IPrimVal fc (I (lineOf fc))))
