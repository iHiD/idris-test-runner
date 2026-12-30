module Main

import Maze

count : Nat -> Int
count Z = 0
count (S k) =
  1 + count k

walk : Nat -> IO Int
walk Z = pure 0
walk (S k) = do
  move
  rest <- walk k
  pure (rest + 1)

main : IO ()
main = do
  move
  turnLeft; move
  ahead <- canMove
  if ahead
    then move
    else turnLeft
  (a, b) <- pure (the Int 1, "x")
  for_ [1, 2] $ \i => do
    move
  case a of
    1 => move
    _ => pure ()
  let c = count 3
  n <- walk 2
  printLn (helper n + c)
  where
    helper : Int -> Int
    helper x = x * 2
