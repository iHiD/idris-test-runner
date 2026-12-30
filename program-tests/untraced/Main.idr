module Main

import Maze

main : IO ()
main = do
    let found = do
          x <- Just 1
          pure (x + 1)
    move
    printLn found
