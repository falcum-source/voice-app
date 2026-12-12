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

MOUSE_WAG = MOUSE[:-2] + [
    "........pp.ttt.",
    "...........t...",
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


# Ribbon: a dark stitched arrow with a bow (the bow takes the picked colour).
BIG_ARROW = [
    "l.........",
    "ll........",
    "ldd.......",
    "lddd......",
    "ldwdd.....",
    "lddwdd....",
    "ldwdwdd...",
    "lddddddDD.",
    "lddddDDDDD",
    "lddddD....",
    "lddD......",
    "ldD.......",
    "lD........",
]

BOW = [
    "bb.....bb",
    "bBbb.bbBb",
    "bBBbKbBBb",
    "bBbb.bbBb",
    "bb.bKb.bb",
    "...b.b...",
    "..bb.bb..",
]

HEART = [
    ".bbb.bbb.",
    "bWWbbbbbb",
    "bWbbbbbbb",
    "bbbbbbbbB",
    ".bbbbbbB.",
    "..bbbbB..",
    "...bbB...",
    "....B....",
]

HEART_SMALL = [
    ".bb.bb.",
    "bWbbbbb",
    "bbbbbbB",
    ".bbbbB.",
    "..bbB..",
    "...B...",
]

# Lavender: a lavender arrow on a cluster of crystals, with a sparkle, and a bubbling cauldron.
CRYSTALS = [
    "...c.....",
    "..cCc.c..",
    "..cCcCc..",
    ".gcCcCcg.",
    "ggcCcCcgg",
    ".yggggy..",
]

POT = [
    "PPPPPPPPPPP",
    ".PgggGgggP.",
    "ppppppppppp",
    "pppppppppUp",
    "pppppppppUp",
    ".ppppypppU.",
    "..ppppppU..",
    ".pp.....pp.",
]

SPARK_BIG = [
    "..y..",
    "..y..",
    "yyYyy",
    "..y..",
    "..y..",
]

SPARK_SMALL = [
    ".y.",
    "yYy",
    ".y.",
]

BUBBLE = ["G"]
BUBBLE_BIG = [".G.", "GGG", ".G."]


def recolor(g, swap):
    return [''.join(swap.get(c, c) for c in r) for r in g]


def blink(head, skin):
    """The same head with its eyes shut."""
    out = []
    for r in head:
        if 'w' in r and 'e' in r:
            r = r.replace('w', 'e')
        elif 'e' in r:
            r = r.replace('e', skin)
        out.append(r)
    return out


def hourglass(step, glass='w', sand='f'):
    """The hourglass with its sand running down: step 0 (all at the top) to 2 (nearly all at the bottom)."""
    rows = [
        [
            "gggggggggg",
            ".gwwwwwwg.",
            ".gwffffwg.",
            ".gwffffwg.",
            "..gwffwg..",
            "...gwwg...",
            "...gwfg...",
            "..gwwfwg..",
            ".gwwwfwwg.",
            ".gwwwwwwg.",
            ".gwwwffwg.",
            "gggggggggg",
        ],
        [
            "gggggggggg",
            ".gwwwwwwg.",
            ".gwwwwwwg.",
            ".gwwffwwg.",
            "..gwffwg..",
            "...gwfg...",
            "...gwfg...",
            "..gwwfwg..",
            ".gwwwfwwg.",
            ".gwwffwwg.",
            ".gwffffwg.",
            "gggggggggg",
        ],
        [
            "gggggggggg",
            ".gwwwwwwg.",
            ".gwwwwwwg.",
            ".gwwwwwwg.",
            "..gwwfwg..",
            "...gwfg...",
            "...gwwg...",
            "..gwwwwg..",
            ".gwwffwwg.",
            ".gwffffwg.",
            ".gffffffg.",
            "gggggggggg",
        ],
    ][step]
    return recolor(rows, {'w': glass, 'f': sand})


def anim(frames, hot, ms, seq=None):
    """A moving cursor: its frames (each a list of layers), shown [ms] apart in the order [seq]."""
    return {'frames': frames, 'hot': hot, 'ms': ms, 'seq': seq or list(range(len(frames)))}


def blinking(head, skin, at, front, hot):
    """A character that blinks every three seconds or so, under [front] (the arrow or the hand)."""
    x, y = at
    return anim([[(head, x, y), front], [(blink(head, skin), x, y), front]], hot, 125, [0] * 24 + [1])


def twinkling(layers, at, hot):
    """[layers] with a little sparkle beside them that twinkles now and then."""
    x, y = at
    return anim(
        [layers, layers + [(SPARK_SMALL, x + 1, y + 1)], layers + [(SPARK_BIG, x, y)]],
        hot, 140, [0, 0, 0, 0, 0, 0, 1, 2, 2, 1],
    )


def hourglass_anim(glass='w', sand='f'):
    return anim([[(hourglass(i, glass, sand), 3, 2)] for i in range(3)], (7, 7), 380, [0, 1, 2, 2])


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
        'arrow': blinking(NOVA_HEAD, 's', (3, 2), (ARROW, 1, 1), (1, 1)),
        'hand': blinking(NOVA_HEAD, 's', (3, 2), (HAND, 1, 1), (2, 1)),
    },
    'witch': {
        'name': 'Ember',
        'tint': {'p': 0, 'P': -1, 'g': 0.4},
        'colors': {
            'k': OUTLINE, 'a': '#ffffff', 'A': '#c8bfe0', 'p': '#5b3a8f', 'P': '#3a2463', 'y': '#ffcf4a',
            'h': '#ff6a3d', 'H': '#c23b22', 's': '#ffe1cf', 'S': '#f1b8a3', 'e': '#3c1f5c', 'w': '#ffffff',
            'm': '#c2445f', 'f': '#ffffff', 'g': '#8b62d9', 'r': '#e5394b',
        },
        'arrow': blinking(WITCH_HEAD, 's', (2, 1), (ARROW, 1, 1), (1, 1)),
        'hand': blinking(WITCH_HEAD, 's', (2, 1), (HAND, 1, 1), (2, 1)),
    },
    'destinova': {
        'name': 'Destinova',
        'tint': {'l': 0, 'g': -0.4, 'G': -1, 'A': 0.5, 'f': 0},
        'colors': {
            'k': '#16200a', 'a': '#ffffff', 'A': '#c4ec6c', 'l': '#c4ec6c', 'g': '#9fd44a', 'G': '#6f9e2c',
            'd': '#2a3a14', 'e': '#16200a', 'w': '#ffffff', 'm': '#16200a', 'f': '#c4ec6c', 'r': '#e5394b',
            'p': '#f59ab0',
        },
        'arrow': blinking(DEE_BODY, 'l', (4, 5), (ARROW, 1, 1), (1, 1)),
        'hand': blinking(DEE_BODY, 'l', (4, 5), (HAND, 1, 1), (2, 1)),
    },
    'mouse': {
        'name': 'Mouse',
        'tint': {'b': 0, 'B': -1, 'g': 0},
        'colors': {
            'k': '#2a1d1a', 'b': '#a08878', 'B': '#7a6457', 'n': '#ff8fa8', 'p': '#ff9fb0', 'e': '#1a1010',
            't': '#e07f92', 'P': '#d96b85', 's': '#e8a9a0', 'S': '#c77f78', 'c': '#efe2d6', 'N': '#d96b85', 'a': '#ffffff', 'A': '#c9b5a8', 'f': '#f2e6dc',
            'g': '#a08878', 'w': '#ffffff', 'r': '#e5394b',
        },
        'arrow': anim([[(MOUSE, 1, 1)], [(MOUSE_WAG, 1, 1)]], (1, 1), 200, [0, 1, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0]),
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
        'wait': hourglass_anim('s', 'v'),
    },
    'ribbon': {
        'name': 'Ribbon',
        'tint': {'b': 0, 'B': -1, 'K': -1.4, 'W': 1},
        'colors': {
            'k': '#101014', 'l': '#8c8c9c', 'd': '#3c3c48', 'D': '#24242c', 'w': '#f4f2ff', 'b': '#c9b8ff',
            'B': '#8d78d6', 'K': '#5d4aa8', 'W': '#f1ecff', 'a': '#34343e', 'A': '#24242c', 'f': '#5a5a66',
            'g': '#5a5a66', 'r': '#5a5a66', 'y': '#f1ecff', 'Y': '#ffffff',
        },
        'arrow': twinkling([(BIG_ARROW, 1, 1), (BOW, 7, 9)], (11, 1), (1, 1)),
        'hand': twinkling([(HAND, 1, 1), (BOW, 6, 9)], (11, 1), (2, 1)),
        'wait': anim([[(HEART, 4, 4)], [(HEART_SMALL, 5, 5)]], (8, 8), 320, [0, 1, 0, 0]),
    },
    'lavender': {
        'name': 'Lavender',
        'tint': {'l': 1, 'd': 0, 'D': -1, 'a': 0.6, 'A': 0, 'f': 0.3},
        'colors': {
            'k': '#2a1a3a', 'l': '#d9c6f5', 'd': '#a98bd9', 'D': '#6f4fa3', 'w': '#a98bd9', 'c': '#7d4fc4',
            'C': '#c9a6ff', 'g': '#7a9a5a', 'y': '#ffcf4a', 'Y': '#ffffff', 'a': '#d9c6f5', 'A': '#a98bd9',
            'p': '#3a2a4a', 'P': '#55406b', 'U': '#251a30', 'G': '#8de07a', 'f': '#c3a6ef', 'r': '#8a2f45',
        },
        'arrow': twinkling([(BIG_ARROW, 1, 1), (CRYSTALS, 7, 10)], (11, 1), (1, 1)),
        'hand': twinkling([(HAND, 1, 1), (CRYSTALS, 7, 10)], (11, 1), (2, 1)),
        'wait': anim(
            [
                [(POT, 3, 8), (BUBBLE, 6, 6), (BUBBLE_BIG, 9, 4)],
                [(POT, 3, 8), (BUBBLE_BIG, 5, 4), (BUBBLE, 10, 2)],
                [(POT, 3, 8), (BUBBLE, 6, 2), (BUBBLE, 9, 6)],
            ],
            (8, 8), 260,
        ),
    },
}

SHARED = {
    'text': ([(IBEAM, 4, 1)], (7, 7)),
    'ew': ([(EW, 1, 5)], (8, 8)),
    'ns': ([(transpose(EW), 5, 1)], (8, 8)),
    'nwse': ([(NWSE, 1, 1)], (7, 7)),
    'nesw': ([(flip_h(NWSE), 1, 1)], (7, 7)),
    'move': ([(MOVE, 1, 1)], (7, 7)),
    'wait': hourglass_anim(),
    'no': ([(NO, 1, 1)], (7, 7)),
}

KINDS = ['arrow', 'hand', 'text', 'wait', 'no', 'move', 'ew', 'ns', 'nwse', 'nesw']


SIZE = 17


def entry(theme_id, kind):
    """A cursor as a dict: frames (each a list of layers), hot, ms and seq."""
    e = THEMES[theme_id].get(kind) or SHARED[kind]
    if isinstance(e, dict):
        return e
    layers, hot = e
    return {'frames': [layers], 'hot': hot, 'ms': 0, 'seq': [0]}


def render_layers(layers, size=SIZE, where=''):
    """A size x size grid of colour letters ('.' empty) from layers."""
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
    assert all(c in '.k' for c in edge), f'{where}: drawing touches the edge'
    return rows


def render(theme_id, kind, frame=0):
    """One frame of a cursor: (grid, hot)."""
    e = entry(theme_id, kind)
    return render_layers(e['frames'][frame], where=f'{theme_id} {kind}'), e['hot']
