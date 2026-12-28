module Main

import Maze

partial
direction : Int -> String
direction 1 = "left"

partial
main : IO ()
main = do
    move
    putStrLn (direction 2)
