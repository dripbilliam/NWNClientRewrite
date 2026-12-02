extends RefCounted
# Original region graph data shared with src/tile_path_node_data.js.
const NODES := [
	[  # SET PathNode A
		[Vector2(5, 5)],
		[Vector2(5, 10), Vector2(0, 5), Vector2(10, 5), Vector2(5, 0)],
		[0, 0, 0, 0]
	],
	[  # SET PathNode B
		[Vector2(9, 9), Vector2(2.5, 2.5)],
		[Vector2(5, 10), Vector2(0, 7.5), Vector2(0, 2.5), Vector2(2.5, 0), Vector2(7.5, 0), Vector2(10, 5)],
		[0, 0, 1, 1, 0, 0]
	],
	[  # SET PathNode C
		[Vector2(2.5, 5), Vector2(7.5, 5)],
		[Vector2(2.5, 10), Vector2(0, 5), Vector2(2.5, 0), Vector2(7.5, 0), Vector2(10, 5), Vector2(7.5, 10)],
		[0, 0, 0, 1, 1, 1]
	],
	[  # SET PathNode D
		[Vector2(2.5, 7.5), Vector2(2.5, 2.5), Vector2(7.5, 2.5), Vector2(7.5, 7.5)],
		[Vector2(2.5, 10), Vector2(0, 7.5), Vector2(0, 2.5), Vector2(2.5, 0), Vector2(7.5, 0), Vector2(10, 2.5), Vector2(10, 7.5), Vector2(7.5, 10)],
		[0, 0, 1, 1, 2, 2, 3, 3]
	],
	[  # SET PathNode E
		[Vector2(2.5, 7.5), Vector2(2.5, 2.5), Vector2(7.5, 5)],
		[Vector2(2.5, 10), Vector2(0, 7.5), Vector2(0, 2.5), Vector2(2.5, 0), Vector2(7.5, 0), Vector2(10, 5), Vector2(7.5, 10)],
		[0, 0, 1, 1, 2, 2, 2]
	],
	[  # SET PathNode F
		[Vector2(5, 5)],
		[Vector2(2.5, 10), Vector2(0, 5), Vector2(2.5, 0), Vector2(7.5, 0), Vector2(10, 5), Vector2(7.5, 10)],
		[0, 0, 0, 0, 0, 0]
	],
	[  # SET PathNode G
		[Vector2(5, 5)],
		[Vector2(2.5, 10), Vector2(0, 5), Vector2(5, 0), Vector2(10, 5), Vector2(7.5, 10)],
		[0, 0, 0, 0, 0]
	],
	[  # SET PathNode H
		[Vector2(5, 5)],
		[Vector2(0, 5), Vector2(5, 0)],
		[0, 0]
	],
	[  # SET PathNode I
		[Vector2(5, 5)],
		[Vector2(5, 10), Vector2(0, 5), Vector2(5, 0)],
		[0, 0, 0]
	],
	[  # SET PathNode J
		[Vector2(2.5, 2.5), Vector2(7.5, 7.5)],
		[Vector2(0, 5), Vector2(5, 0), Vector2(10, 5), Vector2(5, 10)],
		[0, 0, 1, 1]
	],
	[  # SET PathNode K
		[Vector2(2.5, 5), Vector2(5, 2.5), Vector2(7.5, 7.5)],
		[Vector2(2.5, 10), Vector2(0, 5), Vector2(5, 0), Vector2(10, 2.5), Vector2(10, 7.5), Vector2(7.5, 10)],
		[0, 0, 1, 1, 2, 2]
	],
	[  # SET PathNode L
		[Vector2(5, 5)],
		[Vector2(5, 10), Vector2(5, 0)],
		[0, 0]
	],
	[  # SET PathNode M
		[Vector2(2.5, 5), Vector2(7.5, 5)],
		[Vector2(2.5, 10), Vector2(2.5, 0), Vector2(7.5, 10), Vector2(7.5, 0)],
		[0, 0, 1, 1]
	],
	[  # SET PathNode N
		[Vector2(5, 5)],
		[Vector2(5, 10)],
		[0]
	],
	[  # SET PathNode O
		[Vector2(2.5, 7.5), Vector2(5, 5), Vector2(7.5, 2.5)],
		[Vector2(2.5, 10), Vector2(0, 7.5), Vector2(0, 2.5), Vector2(2.5, 0), Vector2(7.5, 0), Vector2(10, 2.5), Vector2(10, 7.5), Vector2(7.5, 10)],
		[0, 0, 1, 1, 2, 2, 1, 1]
	],
	[  # SET PathNode P
		[],
		[],
		[]
	],
	[  # SET PathNode Q
		[Vector2(2.5, 6), Vector2(5, 5)],
		[Vector2(2.5, 10), Vector2(0, 5), Vector2(5, 0), Vector2(10, 5), Vector2(7.5, 10)],
		[0, 0, 1, 1, 1]
	],
	[  # SET PathNode R
		[Vector2(2.5, 6), Vector2(5, 5)],
		[Vector2(2.5, 0), Vector2(0, 5), Vector2(5, 10), Vector2(10, 5), Vector2(7.5, 0)],
		[0, 0, 1, 1, 1]
	],
	[  # SET PathNode S
		[Vector2(2.5, 5), Vector2(7.5, 5)],
		[Vector2(2.5, 10), Vector2(0, 5), Vector2(7.5, 10), Vector2(10, 5)],
		[0, 0, 1, 1]
	],
	[  # SET PathNode T
		[],
		[],
		[]
	],
	[  # SET PathNode U
		[Vector2(2.5, 5), Vector2(7.5, 5)],
		[Vector2(0, 5), Vector2(5, 0), Vector2(5, 10), Vector2(10, 5)],
		[0, 1, 1, 1]
	],
	[  # SET PathNode V
		[Vector2(5, 7.5), Vector2(5, 3.75)],
		[Vector2(5, 10), Vector2(5, 0), Vector2(10, 5)],
		[0, 1, 1]
	],
	[  # SET PathNode W
		[Vector2(5, 7.5), Vector2(5, 3.75)],
		[Vector2(5, 10), Vector2(5, 0), Vector2(0, 5)],
		[0, 1, 1]
	],
	[  # SET PathNode X
		[Vector2(5, 7.5), Vector2(2.5, 5)],
		[Vector2(5, 10), Vector2(0, 5)],
		[0, 1]
	],
	[  # SET PathNode Y
		[Vector2(5, 7.5), Vector2(5, 2.5)],
		[Vector2(5, 10), Vector2(5, 0)],
		[0, 1]
	],
	[  # SET PathNode Z
		[Vector2(5, 5)],
		[Vector2(0, 7.5), Vector2(0, 2.5), Vector2(2.5, 0), Vector2(7.5, 0), Vector2(10, 5), Vector2(5, 10)],
		[0, 0, 0, 0, 0, 0]
	],
	[  # SET PathNode [
		[],
		[],
		[]
	],
	[  # SET PathNode \
		[],
		[],
		[]
	],
	[  # SET PathNode ]
		[],
		[],
		[]
	],
	[  # SET PathNode ^
		[],
		[],
		[]
	],
	[  # SET PathNode _
		[],
		[],
		[]
	],
	[  # SET PathNode `
		[],
		[],
		[]
	],
	[  # SET PathNode a
		[Vector2(5, 5), Vector2(7.5, 7.5)],
		[Vector2(2.5, 10), Vector2(0, 5), Vector2(5, 0), Vector2(10, 5), Vector2(7.5, 10)],
		[0, 0, 0, 0, 1]
	],
	[  # SET PathNode b
		[Vector2(2.5, 7.5), Vector2(5, 5)],
		[Vector2(2.5, 10), Vector2(0, 5), Vector2(5, 0), Vector2(10, 5), Vector2(7.5, 10)],
		[0, 1, 1, 1, 1]
	],
	[  # SET PathNode c
		[Vector2(5, 5)],
		[Vector2(1, 10), Vector2(0, 5), Vector2(5, 0), Vector2(10, 5), Vector2(9, 10), Vector2(5, 10)],
		[0, 0, 0, 0, 0, 0]
	],
	[  # SET PathNode d
		[Vector2(5, 5), Vector2(5, 9)],
		[Vector2(1, 10), Vector2(0, 5), Vector2(5, 0), Vector2(10, 5), Vector2(9, 10), Vector2(5, 10)],
		[0, 0, 0, 0, 0, 1]
	],
	[  # SET PathNode e
		[Vector2(9, 9), Vector2(5, 5), Vector2(1, 1)],
		[Vector2(5, 10), Vector2(0, 9), Vector2(0, 5), Vector2(0, 1), Vector2(1, 0), Vector2(5, 0), Vector2(9, 0), Vector2(10, 5)],
		[0, 0, 1, 2, 2, 1, 0, 0]
	],
	[  # SET PathNode f
		[Vector2(9, 5), Vector2(5, 5), Vector2(1, 5)],
		[Vector2(1, 10), Vector2(0, 5), Vector2(1, 0), Vector2(5, 0), Vector2(9, 0), Vector2(10, 5), Vector2(9, 10), Vector2(5, 10)],
		[2, 2, 2, 1, 0, 0, 0, 1]
	],
	[  # SET PathNode g
		[Vector2(9, 5), Vector2(1, 5)],
		[Vector2(1, 10), Vector2(0, 5), Vector2(1, 0), Vector2(5, 0), Vector2(9, 0), Vector2(10, 5), Vector2(9, 10), Vector2(5, 10)],
		[1, 1, 1, 1, 0, 0, 0, 1]
	],
	[  # SET PathNode h
		[Vector2(9, 9), Vector2(1, 1)],
		[Vector2(5, 10), Vector2(0, 9), Vector2(0, 5), Vector2(0, 1), Vector2(1, 0), Vector2(5, 0), Vector2(9, 0), Vector2(10, 5)],
		[0, 0, 0, 1, 1, 0, 0, 0]
	],
	[  # SET PathNode i
		[Vector2(9, 5), Vector2(5, 5), Vector2(1, 5)],
		[Vector2(5, 10), Vector2(0, 9), Vector2(0, 5), Vector2(0, 1), Vector2(5, 0), Vector2(10, 1), Vector2(10, 5), Vector2(10, 9)],
		[1, 1, 2, 1, 1, 1, 0, 1]
	],
	[  # SET PathNode j
		[Vector2(9, 5), Vector2(5, 9), Vector2(1, 5), Vector2(5, 1)],
		[Vector2(5, 10), Vector2(0, 9), Vector2(0, 5), Vector2(0, 1), Vector2(5, 0), Vector2(10, 1), Vector2(10, 5), Vector2(10, 9)],
		[1, 1, 2, 3, 3, 3, 0, 1]
	],
	[  # SET PathNode k
		[Vector2(9, 5), Vector2(5, 5), Vector2(1, 9), Vector2(1, 1)],
		[Vector2(1, 10), Vector2(0, 9), Vector2(0, 5), Vector2(0, 1), Vector2(1, 0), Vector2(5, 0), Vector2(9, 0), Vector2(10, 5), Vector2(9, 10), Vector2(5, 10)],
		[2, 2, 1, 3, 3, 1, 0, 0, 0, 1]
	],
	[  # SET PathNode l
		[Vector2(5, 5), Vector2(9, 9), Vector2(1, 9), Vector2(1, 1), Vector2(9, 1)],
		[Vector2(1, 10), Vector2(0, 9), Vector2(0, 5), Vector2(0, 1), Vector2(1, 0), Vector2(5, 0), Vector2(9, 0), Vector2(10, 1), Vector2(10, 5), Vector2(10, 9), Vector2(9, 10), Vector2(5, 10)],
		[2, 2, 0, 3, 3, 0, 4, 4, 0, 1, 1, 0]
	],
	[  # SET PathNode m
		[Vector2(5, 5), Vector2(9, 9), Vector2(1, 9), Vector2(1, 1), Vector2(9, 1)],
		[Vector2(1, 10), Vector2(0, 9), Vector2(0, 1), Vector2(1, 0), Vector2(5, 0), Vector2(9, 0), Vector2(10, 1), Vector2(10, 9), Vector2(9, 10), Vector2(5, 10)],
		[2, 2, 3, 3, 0, 4, 4, 1, 1, 0]
	],
	[  # SET PathNode n
		[Vector2(5, 9), Vector2(9, 9), Vector2(1, 9), Vector2(1, 1), Vector2(5, 1), Vector2(9, 1)],
		[Vector2(1, 10), Vector2(0, 9), Vector2(0, 1), Vector2(1, 0), Vector2(5, 0), Vector2(9, 0), Vector2(10, 1), Vector2(10, 9), Vector2(9, 10), Vector2(5, 10)],
		[2, 2, 3, 3, 4, 5, 5, 1, 1, 0]
	],
	[  # SET PathNode o
		[Vector2(9, 5), Vector2(5, 5), Vector2(1, 9), Vector2(1, 1)],
		[Vector2(1, 10), Vector2(0, 9), Vector2(0, 1), Vector2(1, 0), Vector2(5, 0), Vector2(9, 0), Vector2(10, 5), Vector2(9, 10), Vector2(5, 10)],
		[2, 2, 3, 3, 1, 0, 0, 0, 1]
	],
	[  # SET PathNode p
		[Vector2(9, 5), Vector2(1, 5), Vector2(1, 9), Vector2(1, 1)],
		[Vector2(1, 10), Vector2(0, 9), Vector2(0, 5), Vector2(0, 1), Vector2(1, 0), Vector2(9, 0), Vector2(10, 5), Vector2(9, 10)],
		[2, 2, 1, 3, 3, 0, 0, 0]
	],
	[  # SET PathNode q
		[Vector2(9, 5), Vector2(1, 9), Vector2(1, 1)],
		[Vector2(1, 10), Vector2(0, 9), Vector2(0, 5), Vector2(0, 1), Vector2(1, 0), Vector2(9, 0), Vector2(10, 5), Vector2(9, 10)],
		[1, 1, 0, 2, 2, 0, 0, 0]
	],
	[  # SET PathNode r
		[Vector2(1, 9), Vector2(0, 5), Vector2(1, 1), Vector2(5, 0), Vector2(9, 1), Vector2(10, 5), Vector2(9, 9), Vector2(5, 10)],
		[Vector2(1, 10), Vector2(0, 9), Vector2(0, 5), Vector2(0, 1), Vector2(1, 0), Vector2(5, 0), Vector2(9, 0), Vector2(10, 1), Vector2(10, 5), Vector2(10, 9), Vector2(9, 10), Vector2(5, 10)],
		[0, 0, 1, 2, 2, 3, 4, 4, 5, 6, 6, 7]
	],
	[  # SET PathNode s
		[Vector2(1, 9), Vector2(0, 5), Vector2(1, 1), Vector2(5, 0), Vector2(9, 1), Vector2(10, 5), Vector2(9, 9)],
		[Vector2(1, 10), Vector2(0, 9), Vector2(0, 5), Vector2(0, 1), Vector2(1, 0), Vector2(5, 0), Vector2(9, 0), Vector2(10, 1), Vector2(10, 5), Vector2(10, 9), Vector2(9, 10)],
		[0, 0, 1, 2, 2, 3, 4, 4, 5, 6, 6]
	],
	[  # SET PathNode t
		[Vector2(5, 5), Vector2(1, 9), Vector2(1, 1), Vector2(9, 1), Vector2(9, 9)],
		[Vector2(1, 10), Vector2(0, 9), Vector2(0, 1), Vector2(1, 0), Vector2(5, 0), Vector2(9, 0), Vector2(10, 1), Vector2(10, 5), Vector2(10, 9), Vector2(9, 10)],
		[1, 1, 2, 2, 0, 3, 3, 0, 4, 4]
	],
	[  # SET PathNode u
		[Vector2(5, 5), Vector2(1, 9), Vector2(1, 1), Vector2(9, 1), Vector2(9, 9)],
		[Vector2(1, 10), Vector2(0, 9), Vector2(0, 1), Vector2(1, 0), Vector2(5, 0), Vector2(9, 0), Vector2(10, 1), Vector2(10, 5), Vector2(10, 9), Vector2(9, 10), Vector2(5, 10)],
		[1, 1, 2, 2, 0, 3, 3, 0, 4, 4, 0]
	],
	[  # SET PathNode v
		[Vector2(5, 5), Vector2(1, 5), Vector2(1, 9), Vector2(1, 1), Vector2(9, 1), Vector2(9, 9)],
		[Vector2(1, 10), Vector2(0, 9), Vector2(0, 5), Vector2(0, 1), Vector2(1, 0), Vector2(5, 0), Vector2(9, 0), Vector2(10, 1), Vector2(10, 5), Vector2(10, 9), Vector2(9, 10), Vector2(5, 10)],
		[2, 2, 1, 3, 3, 0, 4, 4, 0, 5, 5, 0]
	],
	[  # SET PathNode w
		[Vector2(5, 9), Vector2(1, 5), Vector2(5, 1), Vector2(9, 5)],
		[Vector2(5, 10), Vector2(0, 5), Vector2(10, 5), Vector2(5, 0)],
		[0, 1, 2, 3]
	],
	[  # SET PathNode x
		[Vector2(2.5, 7.5), Vector2(2.5, 2.5), Vector2(7.5, 2.5)],
		[Vector2(2.5, 10), Vector2(0, 7.5), Vector2(0, 2.5), Vector2(2.5, 0), Vector2(7.5, 0), Vector2(10, 2.5)],
		[0, 0, 1, 1, 2, 2]
	],
]
