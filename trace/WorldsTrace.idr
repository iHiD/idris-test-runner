||| Sends the lines a program runs, the values they set, and each print with its line.
|||
||| bin/build-program.sh wraps the student's declarations in
||| `%runElab instrument <shift> `[ ... ]`, so the compiler hands them to
||| `instrument` as data, with every node at its place in the file.
||| `instrument` adds the calls below to each statement, function clause,
||| case alternative, `let` and lambda, and declares the result.
|||
||| Code that runs in IO sends its events as actions, so they come when the
||| code runs. Pure code sends them through unsafePerformIO, when Idris works
||| out the value. A function's type says which it is.
module WorldsTrace

import Data.IORef
import Data.String
import Interop
import public Language.Reflection

%language ElabReflection
%default covering

-- The events ------------------------------------------------------------------

lineLimit : Int
lineLimit = 10000

escape : String -> String
escape = pack . concatMap escapeChar . unpack
  where
    escapeChar : Char -> List Char
    escapeChar '\t' = ['\\', 't']
    escapeChar '\n' = ['\\', 'n']
    escapeChar '\r' = ['\\', 'r']
    escapeChar '\\' = ['\\', '\\']
    escapeChar c = [c]

-- A top-level value with no arguments is worked out once, so every line shares it.
linesSent : IORef Int
linesSent = unsafePerformIO (newIORef 0)

export
lineStarted : HasIO io => Int -> io ()
lineStarted line = liftIO $ do
  sent <- readIORef linesSent
  when (sent <= lineLimit) $ do
    writeIORef linesSent (sent + 1)
    if sent < lineLimit
      then event ["@line_started", show line]
      else event ["@lines_stopped", show line]

-- A long value, such as a long list, is cut. After the line limit, no value is worked out.
export
changed : HasIO io => Int -> String -> Maybe (Lazy String) -> io ()
changed line name value = liftIO $ do
  sent <- readIORef linesSent
  when (sent <= lineLimit) $
    case value of
      Just text =>
        let cut = if length text > 200 then substr 0 200 text ++ "..." else text in
        event ["@variable_changed", show line, name, escape cut]
      Nothing => pure ()

export
lineIn : Int -> Lazy a -> a
lineIn line x = unsafePerformIO (lineStarted line >> pure (force x))

export
changedIn : Int -> String -> Maybe (Lazy String) -> Lazy a -> a
changedIn line name value x = unsafePerformIO (changed line name value >> pure (force x))

-- Each print sends its text with the line that printed it, in place of writing to stdout.
export
putStrAt : HasIO io => Int -> String -> io ()
putStrAt line text = liftIO $ event ["@stdout_written", show line, escape text]

export
putStrLnAt : HasIO io => Int -> String -> io ()
putStrLnAt line text = putStrAt line (text ++ "\n")

export
printAt : (HasIO io, Show a) => Int -> a -> io ()
printAt line x = putStrAt line (show x)

export
printLnAt : (HasIO io, Show a) => Int -> a -> io ()
printLnAt line x = putStrLnAt line (show x)

export
putCharAt : HasIO io => Int -> Char -> io ()
putCharAt line c = putStrAt line (singleton c)

||| `show x` if x's type has a Show implementation, and Nothing if it hasn't.
export %macro
shown : {0 a : Type} -> a -> Elab (Maybe (Lazy String))
shown x = do
  t <- quote x
  try (check `(Just (delay (show ~t)))) (check `(Nothing))

-- The instrumenter ----------------------------------------------------------------

int : Int -> TTImp
int n = IPrimVal EmptyFC (I n)

str : String -> TTImp
str s = IPrimVal EmptyFC (Str s)

-- Lines that the traced copy of the file has added above the quotation.
record Shift where
  constructor MkShift
  by : Int

moveFC : Shift -> FC -> FC
moveFC s (MkFC o (l, c) (l2, c2)) = MkFC o (l - s.by, c) (l2 - s.by, c2)
moveFC s (MkVirtualFC o (l, c) (l2, c2)) = MkVirtualFC o (l - s.by, c) (l2 - s.by, c2)
moveFC _ EmptyFC = EmptyFC

-- The line in the student's file, or 0 for code the compiler made up.
lineAt : Shift -> FC -> Int
lineAt _ EmptyFC = 0
lineAt s fc = lineOf fc - s.by

baseName : Name -> String
baseName (NS _ n) = baseName n
baseName (UN (Basic n)) = n
baseName _ = ""

isOp : String -> TTImp -> Bool
isOp op (IVar _ n) = baseName n == op
isOp _ _ = False

isChain : TTImp -> Bool
isChain (IApp _ (IApp _ op _) _) = isOp ">>" op || isOp ">>=" op
isChain (ILet _ _ _ _ _ _ body) = isChain body
isChain _ = False

-- A do block's place starts at `do`, and its first statement's at the statement.
firstStatement : TTImp -> TTImp
firstStatement e@(IApp _ (IApp _ op first) _) =
  if isOp ">>" op || isOp ">>=" op then firstStatement first else e
firstStatement (ILocal _ _ body) = firstStatement body
firstStatement e = e

-- How the code at a place runs.
data Runs = Action | Value

-- The student's variables have plain names. A do block's pattern binding
-- (`(a, b) <- e`) goes through a lambda with a machine name.
userName : Name -> Maybe String
userName (UN (Basic n)) = case strM n of
  StrCons c _ => if isLower c || c == '_' && n /= "_" then Just n else Nothing
  StrNil => Nothing
userName _ = Nothing

-- The variables a pattern binds: lower-case names in its explicit arguments.
mutual
  patVars : TTImp -> List String
  patVars (IApp _ f x) = argVars f ++ patVars x
  patVars (INamedApp _ f _ _) = argVars f
  patVars (IAutoApp _ f _) = argVars f
  patVars (IBindVar _ n) = toList (userName n)
  patVars (IVar _ n) = toList (userName n)
  patVars (IAs _ _ _ n p) = toList (userName n) ++ patVars p
  patVars (IAlternative _ _ (p :: _)) = patVars p
  patVars _ = []

  -- A pattern's head is a constructor or the function itself, so only its arguments bind.
  argVars : TTImp -> List String
  argVars (IApp _ f x) = argVars f ++ patVars x
  argVars (INamedApp _ f _ _) = argVars f
  argVars (IAutoApp _ f _) = argVars f
  argVars _ = []

-- Sends the line, unless it is `current`, then each variable, then runs `body`.
traced : Runs -> Int -> Int -> List String -> TTImp -> TTImp
traced mode current n vars body =
  let withVars = foldr (addVar mode) body vars in
  if n /= current && n > 0 then addLine mode withVars else withVars
  where
    addVar : Runs -> String -> TTImp -> TTImp
    addVar Action v rest = `(changed ~(int n) ~(str v) (shown ~(IVar EmptyFC (UN (Basic v)))) >> ~rest)
    addVar Value v rest = `(changedIn ~(int n) ~(str v) (shown ~(IVar EmptyFC (UN (Basic v)))) ~rest)

    addLine : Runs -> TTImp -> TTImp
    addLine Action rest = `(lineStarted ~(int n) >> ~rest)
    addLine Value rest = `(lineIn ~(int n) ~rest)

-- The Prelude's prints, and the tracer's versions that take the printing line.
printer : Name -> Maybe Name
printer (NS ns n) = if ns == MkNS ["IO", "Prelude"] || ns == MkNS ["Prelude"] then printer n else Nothing
printer (UN (Basic "putStr")) = Just `{WorldsTrace.putStrAt}
printer (UN (Basic "putStrLn")) = Just `{WorldsTrace.putStrLnAt}
printer (UN (Basic "print")) = Just `{WorldsTrace.printAt}
printer (UN (Basic "printLn")) = Just `{WorldsTrace.printLnAt}
printer (UN (Basic "putChar")) = Just `{WorldsTrace.putCharAt}
printer _ = Nothing

-- Functions that run a lambda once for each item, as an action.
eachItem : List String
eachItem = ["for_", "traverse_", "for", "traverse", "mapM_", "forM_", "mapM", "forM"]

record Context where
  constructor MkContext
  shift : Shift
  -- How the function's own result runs: an IO function's do blocks are actions.
  function : Runs

mutual
  -- One statement of a do block and the statements after it.
  -- `current` is the line of the statement before.
  statements : Context -> Runs -> Int -> TTImp -> TTImp
  statements c m current (IApp fc (IApp fc2 op e) rest) =
    let s = c.shift
        n = lineAt s (getFC e) in
    if isOp ">>" op then
      IApp (moveFC s fc) (IApp (moveFC s fc2) (expr c Value n op) (statement c m current e)) (statements c m n rest)
    else if isOp ">>=" op then
      IApp (moveFC s fc) (IApp (moveFC s fc2) (expr c Value n op) (statement c m current e)) (continuation c m n rest)
    else statement c m current (IApp fc (IApp fc2 op e) rest)
  statements c m current (ILet fc lhsFC q n ty v rest) =
    let l = lineAt c.shift fc in
    traced m current l []
      (ILet (moveFC c.shift fc) lhsFC q n ty (value c l v)
         (traced m l l (toList (userName n)) (statements c m l rest)))
  statements c m current e = statement c m current e

  statement : Context -> Runs -> Int -> TTImp -> TTImp
  statement c m current e =
    let n = lineAt c.shift (getFC e) in
    traced m current n [] (expr c m n e)

  -- What comes after `x <- e`: a lambda that binds x.
  continuation : Context -> Runs -> Int -> TTImp -> TTImp
  continuation c m current (ILam fc q p (Just n) ty body) =
    ILam (moveFC c.shift fc) q p (Just n) ty $ case userName n of
      Just v => traced m current current [v] (statements c m current body)
      Nothing => bindCase c m current body
  continuation c m current e = expr c m current e

  -- `(a, b) <- e` becomes a case on the lambda's argument.
  bindCase : Context -> Runs -> Int -> TTImp -> TTImp
  bindCase c m current (ICase fc opts scr ty alts) =
    ICase (moveFC c.shift fc) opts (expr c Value current scr) ty (map alt alts)
    where
      alt : Clause -> Clause
      alt (PatClause cfc lhs rhs) =
        PatClause (moveFC c.shift cfc) lhs (traced m current current (patVars lhs) (statements c m current rhs))
      alt cl = cl
  bindCase c m current e = statements c m current e

  -- A value that is worked out and kept, such as a let's or an argument's.
  -- A do block there is an action in an IO function.
  value : Context -> Int -> TTImp -> TTImp
  value c current e = expr c (if isChain e then c.function else Value) current e

  -- An expression whose result runs as `m`. `current` is the line already sent for it.
  expr : Context -> Runs -> Int -> TTImp -> TTImp
  expr c m current e@(IApp _ (IApp _ op _) _) =
    if isOp ">>" op || isOp ">>=" op then statements c m current e else app c current e
  expr c m current (ILet fc lhsFC q n ty v body) =
    let l = lineAt c.shift fc in
    traced m current l []
      (ILet (moveFC c.shift fc) lhsFC q n ty (value c l v)
         (traced m l l (toList (userName n)) (statement c m l body)))
  expr c m current (ICase fc opts scr ty alts) =
    let l = lineAt c.shift fc in
    ICase (moveFC c.shift fc) opts (expr c Value current scr) ty (map (alt l) alts)
    where
      alt : Int -> Clause -> Clause
      alt caseLine (PatClause cfc lhs rhs) =
        -- An if's branches have the if's place, so their line is the body's.
        let own = lineAt c.shift cfc
            n = if own == caseLine then lineAt c.shift (getFC rhs) else own in
        PatClause (moveFC c.shift cfc) lhs (traced m current n (patVars lhs) (statement c m n rhs))
      alt _ cl = cl
  expr c m current (ILam fc q p (Just n) ty body) = lambda c m current (ILam fc q p (Just n) ty body)
  expr c m current (ILocal fc ds body) = ILocal (moveFC c.shift fc) (decls c.shift ds) (expr c m current body)
  expr c m current (IAlternative fc t es) = IAlternative (moveFC c.shift fc) t (map (expr c m current) es)
  expr c m current (IDelay fc e) = IDelay (moveFC c.shift fc) (expr c m current e)
  expr c m current (IForce fc e) = IForce (moveFC c.shift fc) (expr c m current e)
  expr c m current (IVar fc n) = case printer n of
    Just p => IApp (moveFC c.shift fc) (IVar (moveFC c.shift fc) p) (int (lineAt c.shift fc))
    Nothing => IVar (moveFC c.shift fc) n
  expr c m current e = app c current e

  -- A lambda's body runs as `m`.
  lambda : Context -> Runs -> Int -> TTImp -> TTImp
  lambda c m current (ILam fc q p (Just n) ty body) =
    let l = lineAt c.shift fc in
    ILam (moveFC c.shift fc) q p (Just n) ty (traced m l l (toList (userName n)) (statement c m l body))
  lambda c m current e = expr c m current e

  app : Context -> Int -> TTImp -> TTImp
  app c current (IApp fc f x) =
    let x' = case x of
               ILam _ _ _ _ _ _ => lambda c (if runsEach f then c.function else Value) current x
               _ => value c current x in
    IApp (moveFC c.shift fc) (expr c Value current f) x'
    where
      runsEach : TTImp -> Bool
      runsEach (IApp _ g _) = runsEach g
      runsEach (IVar _ n) = baseName n `elem` eachItem
      runsEach _ = False
  app c current (INamedApp fc f n x) = INamedApp (moveFC c.shift fc) (expr c Value current f) n (value c current x)
  app c current (IAutoApp fc f x) = IAutoApp (moveFC c.shift fc) (expr c Value current f) (value c current x)
  app c current (IWithApp fc f x) = IWithApp (moveFC c.shift fc) (expr c Value current f) (value c current x)
  app c current e = e

  clause : Context -> Clause -> Clause
  -- A clause sends its line when it binds variables or its body starts on it,
  -- and `main = do` doesn't.
  clause c (PatClause fc lhs rhs) =
    let n = lineAt c.shift fc
        vars = argVars lhs
        line = if null vars && lineAt c.shift (getFC (firstStatement rhs)) /= n then 0 else n in
    PatClause (moveFC c.shift fc) lhs (traced c.function 0 line vars (statement c c.function n rhs))
  clause c (WithClause fc lhs rig wval prf flags cls) =
    WithClause (moveFC c.shift fc) lhs rig (value c 0 wval) prf flags (map (clause c) cls)
  clause c cl = cl

  -- A function whose type ends in `IO a`, or in `io a` for a variable `io`
  -- (`HasIO io => io ()`), runs as an action.
  modeOf : TTImp -> Runs
  modeOf (IPi _ _ _ _ _ ret) = modeOf ret
  modeOf (IApp _ (IVar _ n) _) =
    if baseName n == "IO" || userName n /= Nothing then Action else Value
  modeOf _ = Value

  decls : Shift -> List Decl -> List Decl
  decls s ds = map decl ds
    where
      typeOf : Name -> Maybe TTImp
      typeOf n = head' (mapMaybe claimed ds)
        where
          claimed : Decl -> Maybe TTImp
          claimed (IClaim (MkFCVal _ (MkIClaimData _ _ _ (MkTy _ cn ty)))) =
            if baseName cn.value == baseName n then Just ty else Nothing
          claimed _ = Nothing

      decl : Decl -> Decl
      decl (IDef fc n cls) =
        let c = MkContext s (maybe Value modeOf (typeOf n)) in
        IDef (moveFC s fc) n (map (clause c) cls)
      decl (INamespace fc ns inner) = INamespace fc ns (decls s inner)
      decl (IParameters fc ps inner) = IParameters fc ps (decls s inner)
      decl d = d

||| Declares the student's declarations with the tracer's calls added.
||| `shift` is how many lines the traced copy of the file has added above them.
export
instrument : Int -> List Decl -> Elab ()
instrument shift ds = declare (decls (MkShift shift) ds)
