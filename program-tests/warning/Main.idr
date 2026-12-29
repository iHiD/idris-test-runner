module Main

import Maze

main : IO ()
main = do
  move
  ahead <- canMove
  when (not ahead) ?later
