"""Cursor pixel art for Destinova. Each sprite is 17x17, built from layers.

A theme's 'tint' letters follow the colour picked in Settings: 0 takes that colour, 1 lighter, -1 darker.

A layer is a grid of letters ('.' empty) placed at an offset; each layer gets a dark outline
around it (unless outline=None) and is drawn over the layers before it, outline included.
"""

# ---------- shapes used by several themes ----------

ARROW = [
    "a......",
    "aa.....",
    "aaa....",
    "aaaa...",
    "aaaaa..",
    "aaaaaa.",
    "aaaAAAA",
    "aaA....",
    "aA.....",
    "A......",
]

HAND = [
    ".aa.......",
    ".aa.......",
    ".aa.......",
    ".aakaa....",
    ".aaaaakaa.",
    "aaaaaaaaaA",
    "aaaaaaaaaA",
    ".aaaaaaaaA",
    "..aaaaaaA.",
    "..AAAAAAA.",
]

IBEAM = [
    "fff.fff",
    "...f...",
    "...f...",
    "...f...",
    "...f...",
    "...f...",
    "...f...",
    "...f...",
    "...f...",
    "...f...",
    "...f...",
    "fff.fff",
]

EW = [
    "...f.......f...",
    "..ff.......ff..",
    ".fffffffffffff.",
    "fffffffffffffff",
    ".fffffffffffff.",
    "..ff.......ff..",
    "...f.......f...",
]

NWSE = [
    "ffffff.......",
    "fffff........",
    "ffff.........",
    "fffff........",
    "ff.fff.......",
    "f...fff......",
    ".....fff.....",
    "......fff...f",
    ".......fff.ff",
    "........fffff",
    ".........ffff",
    "........fffff",
    ".......ffffff",
]

MOVE = [
    "......f......",
    ".....fff.....",
    "....fffff....",
    "......f......",
    "..f...f...f..",
    ".ff...f...ff.",
    "fffffffffffff",
    ".ff...f...ff.",
    "..f...f...f..",
    "......f......",
    "....fffff....",
    ".....fff.....",
    "......f......",
]

HOURGLASS = [
    "gggggggggg",
    ".gwwwwwwg.",
    ".gwffffwg.",
    ".gwffffwg.",
    "..gwffwg..",
    "...gwwg...",
    "...gwfg...",
    "..gwwfwg..",
    ".gwwwfwwg.",
    ".gwwfffwg.",
    ".gwffffwg.",
    "gggggggggg",
]

NO = [
    "....rrrrr....",
    "..rrrrrrrrr..",
    ".rrrw...rrrr.",
    ".rr.....rrrr.",
    "rrr....rrrrrr",
    "rr....rrr..rr",
    "rr...rrr...rr",
    "rr..rrr....rr",
    "rrrrrr....rrr",
    ".rrrr.....rr.",
    ".rrrr...rrrr.",
    "..rrrrrrrrr..",
    "....rrrrr....",
]


def flip_h(g):
    return [r[::-1] for r in g]


def transpose(g):
    w = max(len(r) for r in g)
    g = [r.ljust(w, '.') for r in g]
    return [''.join(g[y][x] for y in range(len(g))) for x in range(w)]


# ---------- the characters ----------

# Nova: a chibi with sky-blue hair and a star clip.
NOVA_HEAD = [
    "....hhhhh....",
    "..hhLLLhhhh..",
    ".hhLLhhhhhyh.",
    ".hhhhhhhhyyy.",
    "hhhhhhhhhhyhh",
    "hhhhhhhhhhhhH",
    "hhhshhhhshhhH",
    "hhsssshsssshH",
    "hseesssseeshH",
    "hsewssssewsHH",
    "HspssmmsspsH.",
    ".Hsssssssss..",
    "..SSSSSSSS...",
]

# Ember: a little witch with a big hat and red hair.
WITCH_HEAD = [
    "........pp....",
    "......pppp....",
    ".....pppPp....",
    "....ppppPP....",
    "...pppppppp...",
    "...yyyyyyyy...",
    "pppppppppppppp",
    ".hhhhhhhhhhhh.",
    ".hhshhhhshhhh.",
    ".hsssshssssh..",
    "hseesssseesh..",
    "hsewssssewshh.",
    "hHsmssssssHh..",
    ".hSSSSSSSSh...",
]

# Dee: Destinova's lime mascot, a round blob with headphones and sound waves.
DEE_BODY = [
    "...dddddd...",
    "..d.gggg.d..",
    ".dgllllllgd.",
    "ddlllllllldd",
    "ddleellleedd",
    "ddlewlllewdd",
    "ddlpllmllpdd",
    ".gllllllllg.",
    ".GllllllllG.",
    "..GGGGGGGG..",
]

# The mouse: a little grey-brown mouse pointing up-left with its nose.
MOUSE = [
    "n..............",
    ".bb............",
    ".bbbb..........",
    ".bebbbpp.......",
    "..bbbbpppp.....",
    "..bbbbbpPp.....",
    "...cbbbbpp.....",
    "...ccbbbbbb....",
    "....ccbbbbbb...",
    "....cccbbbbbb..",
    ".....ccbbbbbbB.",
    "......cbbbbbBB.",
    ".......pBBBBB..",
    "........pp..ttt",
    "..............t",
]

FIST = [
    ".ss.......",
    ".ss.......",
    ".ss.......",
    ".ssSss....",
    ".sssssSss.",
    "sssssssssS",
    "sssssssssS",
    ".ssssssssS",
    "..ssssssS.",
    "..nnnnnnn.",
    "..nNnNnNn.",
]

# Fantasy: a sword (tip up-left), an armoured gauntlet and a rune hourglass.
SWORD = [
    "w..............",
    "ww.............",
    ".wsw...........",
    "..wsw..........",
    "...wsw.........",
    "....wsw........",
    ".....wsw.......",
    "......wsw......",
    ".......wsS.g...",
    "........SSgg...",
    ".........gpg...",
    "........ggbb...",
    "........g..bb..",
    "............bp.",
    ".............pp",
]

GAUNTLET = [
    "..mm......",
    ".mwmm.....",
    ".mmMm.....",
    ".mwmm.....",
    ".mmMmmm...",
    ".mwmmwmmm.",
    "mmmmmmmmmM",
    "mwmmmmmmmM",
    ".mmMMMMmM.",
    "..ggggggg.",
    "..gpgygpg.",
    "..ggggggg.",
]

RUNE_GLASS = [
    "gggggggggg",
    ".gssssssg.",
    ".gsvvvvsg.",
    ".gsvvvvsg.",
    "..gsvvsg..",
    "...gsvg...",
    "...gsvg...",
    "..gsvsvg..",
    ".gssvssvg.",
    ".gsvvvvsg.",
    ".gvvvvvvg.",
    "gggggggggg",
]


# ---------- the themes ----------

OUTLINE = '#1b1424'

THEMES = {
    'nova': {
        'name': 'Nova',
        'tint': {'h': 0, 'H': -1, 'L': 1, 'g': 0},
        'colors': {
            'k': OUTLINE, 'a': '#ffffff', 'A': '#b9c3e6', 'h': '#4fa6f0', 'H': '#2c62b8', 'L': '#a6dcff',
            's': '#ffe1cf', 'S': '#f1b8a3', 'e': '#20305c', 'w': '#ffffff', 'p': '#ff8fa8', 'm': '#c2445f',
            'y': '#ffd54a', 'f': '#ffffff', 'g': '#4fa6f0', 'r': '#e5394b',
        },
        'arrow': ([(NOVA_HEAD, 3, 2), (ARROW, 1, 1)], (1, 1)),
        'hand': ([(NOVA_HEAD, 3, 2), (HAND, 1, 1)], (2, 1)),
    },
    'witch': {
        'name': 'Ember',
        'tint': {'p': 0, 'P': -1, 'g': 0.4},
        'colors': {
            'k': OUTLINE, 'a': '#ffffff', 'A': '#c8bfe0', 'p': '#5b3a8f', 'P': '#3a2463', 'y': '#ffcf4a',
            'h': '#ff6a3d', 'H': '#c23b22', 's': '#ffe1cf', 'S': '#f1b8a3', 'e': '#3c1f5c', 'w': '#ffffff',
            'm': '#c2445f', 'f': '#ffffff', 'g': '#8b62d9', 'r': '#e5394b',
        },
        'arrow': ([(WITCH_HEAD, 2, 1), (ARROW, 1, 1)], (1, 1)),
        'hand': ([(WITCH_HEAD, 2, 1), (HAND, 1, 1)], (2, 1)),
    },
    'destinova': {
        'name': 'Destinova',
        'tint': {'l': 0, 'g': -0.4, 'G': -1, 'A': 0.5, 'f': 0},
        'colors': {
            'k': '#16200a', 'a': '#ffffff', 'A': '#c4ec6c', 'l': '#c4ec6c', 'g': '#9fd44a', 'G': '#6f9e2c',
            'd': '#2a3a14', 'e': '#16200a', 'w': '#ffffff', 'm': '#16200a', 'f': '#c4ec6c', 'r': '#e5394b',
            'p': '#f59ab0',
        },
        'arrow': ([(DEE_BODY, 4, 5), (ARROW, 1, 1)], (1, 1)),
        'hand': ([(DEE_BODY, 4, 5), (HAND, 1, 1)], (2, 1)),
    },
    'mouse': {
        'name': 'Mouse',
        'tint': {'b': 0, 'B': -1, 'g': 0},
        'colors': {
            'k': '#2a1d1a', 'b': '#a08878', 'B': '#7a6457', 'n': '#ff8fa8', 'p': '#ff9fb0', 'e': '#1a1010',
            't': '#e07f92', 'P': '#d96b85', 's': '#e8a9a0', 'S': '#c77f78', 'c': '#efe2d6', 'N': '#d96b85', 'a': '#ffffff', 'A': '#c9b5a8', 'f': '#f2e6dc',
            'g': '#a08878', 'w': '#ffffff', 'r': '#e5394b',
        },
        'arrow': ([(MOUSE, 1, 1)], (1, 1)),
        'hand': ([(FIST, 1, 1)], (3, 1)),
    },
    'fantasy': {
        'name': 'Fantasy',
        'tint': {'v': 0, 'y': 0.6},
        'colors': {
            'k': '#0d0b12', 'w': '#f2f5ff', 's': '#a9b4cc', 'S': '#6b7591', 'g': '#d9a62e', 'p': '#8a1f2d',
            'b': '#5a3a24', 'm': '#8790a8', 'M': '#555d75', 'y': '#5be0ff', 'v': '#7a3cff', 'f': '#c9d1e6',
            'r': '#b3162c', 'a': '#f2f5ff', 'A': '#a9b4cc',
        },
        'arrow': ([(SWORD, 1, 1)], (1, 1)),
        'hand': ([(GAUNTLET, 1, 1)], (3, 1)),
        'wait': ([(RUNE_GLASS, 3, 2)], (7, 7)),
    },
}

SHARED = {
    'text': ([(IBEAM, 4, 1)], (7, 7)),
    'ew': ([(EW, 1, 5)], (8, 8)),
    'ns': ([(transpose(EW), 5, 1)], (8, 8)),
    'nwse': ([(NWSE, 1, 1)], (7, 7)),
    'nesw': ([(flip_h(NWSE), 1, 1)], (7, 7)),
    'move': ([(MOVE, 1, 1)], (7, 7)),
    'wait': ([(HOURGLASS, 3, 2)], (7, 7)),
    'no': ([(NO, 1, 1)], (7, 7)),
}

KINDS = ['arrow', 'hand', 'text', 'wait', 'no', 'move', 'ew', 'ns', 'nwse', 'nesw']


SIZE = 17


def render(theme_id, kind, size=SIZE):
    """Returns a size x size grid of colour letters ('.' empty) for one cursor."""
    t = THEMES[theme_id]
    layers, hot = t.get(kind) or SHARED[kind]
    grid = [['.'] * size for _ in range(size)]
    for g, ox, oy in layers:
        cells = {}
        for y, row in enumerate(g):
            for x, c in enumerate(row):
                if c != '.':
                    cells[(x + ox, y + oy)] = c
        outline = set()
        for (x, y) in cells:
            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                p = (x + dx, y + dy)
                if p not in cells:
                    outline.add(p)
        for (x, y) in outline:
            if 0 <= x < size and 0 <= y < size:
                grid[y][x] = 'k'
        for (x, y), c in cells.items():
            if 0 <= x < size and 0 <= y < size:
                grid[y][x] = c
    rows = [''.join(r) for r in grid]
    edge = rows[0] + rows[-1] + ''.join(r[0] + r[-1] for r in rows)
    assert all(c in '.k' for c in edge), f'{theme_id} {kind}: drawing touches the edge'
    return rows, hot
