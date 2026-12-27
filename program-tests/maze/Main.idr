module Main

import Maze

main : IO ()
main = do
    move
    turnLeft
    ahead <- canMove
    when ahead move
    putStrLn "Finished"
