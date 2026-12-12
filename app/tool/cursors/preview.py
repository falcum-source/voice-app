import sys
from PIL import Image, ImageDraw
sys.path.insert(0, '.')
import importlib, sprites
importlib.reload(sprites)
S=6; SIZE=sprites.SIZE; cell=SIZE*S+12
themes=list(sprites.THEMES); kinds=sprites.KINDS
img=Image.new('RGB',(cell*len(kinds)+10, cell*len(themes)+10),'#3a3f4b')
d=ImageDraw.Draw(img)
for ti,t in enumerate(themes):
  for ki,k in enumerate(kinds):
    g,hot=sprites.render(t,k)
    ox=10+ki*cell; oy=10+ti*cell
    d.rectangle([ox-2,oy-2,ox+SIZE*S+1,oy+SIZE*S+1], fill='#2b2f38' if (ti+ki)%2 else '#e8e8ee')
    cols=sprites.THEMES[t]['colors']
    for y,row in enumerate(g):
      for x,c in enumerate(row):
        if c!='.': d.rectangle([ox+x*S,oy+y*S,ox+x*S+S-1,oy+y*S+S-1], fill=cols.get(c,'#ff00ff'))
    hx,hy=hot; d.rectangle([ox+hx*S+S//2-1,oy+hy*S+S//2-1,ox+hx*S+S//2,oy+hy*S+S//2], fill='#00ff00')
img.save('preview.png')
