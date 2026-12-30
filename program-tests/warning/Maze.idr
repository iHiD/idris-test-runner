module Maze

import public Interop

%language ElabReflection

-- Each function is a macro, which gives its call the line of the code that names it.
-- A macro becomes a call to the function next to it, which takes that line first.

export
moveAt : Int -> IO ()
moveAt line = ignore $ Interop.exec "move" line []

public export %macro
move : Elab a
move = atLine `{Maze.moveAt}

export
turnLeftAt : Int -> IO ()
turnLeftAt line = ignore $ Interop.exec "turn_left" line []

public export %macro
turnLeft : Elab a
turnLeft = atLine `{Maze.turnLeftAt}

export
canMoveAt : Int -> IO Bool
canMoveAt line = (== "true") <$> Interop.exec "can_move" line []

public export %macro
canMove : Elab a
canMove = atLine `{Maze.canMoveAt}
