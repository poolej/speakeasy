from PIL import Image, ImageDraw
import sys, math
S = 4                      # draw big, then shrink, for smooth edges
N = 1024 * S
img = Image.new("RGBA", (N, N), (0, 0, 0, 0))
d = ImageDraw.Draw(img)

# dark rounded square, like the writing page; soft vertical gradient
box = (100*S, 100*S, 924*S, 924*S)
grad = Image.new("RGBA", (N, N))
gd = ImageDraw.Draw(grad)
for y in range(N):
    t = y / N
    c = 255
    gd.line([(0, y), (N, y)], fill=(c, c, c, 255))
mask = Image.new("L", (N, N), 0)
ImageDraw.Draw(mask).rectangle((0, 0, N, N), fill=255)
img.paste(grad, (0, 0), mask)

def bez(p0, p1, p2, p3, n=120):
    pts = []
    for i in range(n + 1):
        t = i / n; u = 1 - t
        x = u**3*p0[0] + 3*u*u*t*p1[0] + 3*u*t*t*p2[0] + t**3*p3[0]
        y = u**3*p0[1] + 3*u*u*t*p1[1] + 3*u*t*t*p2[1] + t**3*p3[1]
        pts.append((x*S, y*S))
    return pts

def stroke(pts, w, col):
    # stamp round dots densely along the path: smooth edges, round ends
    r = w*S/2
    dense = []
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        n = max(1, int(math.hypot(x1-x0, y1-y0) / 4))
        dense += [(x0 + (x1-x0)*k/n, y0 + (y1-y0)*k/n) for k in range(n)]
    dense.append(pts[-1])
    for x, y in dense:
        d.ellipse((x-r, y-r, x+r, y+r), fill=col)

ear = (0, 0, 0, 255)
outer = bez((455, 470), (440, 270), (735, 225), (745, 430)) \
      + bez((745, 430), (755, 560), (650, 585), (640, 680))[1:] \
      + bez((640, 680), (630, 790), (520, 805), (505, 745))[1:]
stroke(outer, 58, ear)
inner = bez((545, 470), (545, 375), (665, 360), (665, 450)) \
      + bez((665, 450), (665, 520), (605, 525), (598, 575))[1:]
stroke(inner, 44, ear)

# sound waves coming in from the left
wave = (0, 0, 0, 255)
for r, w in ((115, 34), (195, 34)):
    cx, cy = 400, 490
    pts = [((cx - r*math.cos(math.radians(a)))*S, (cy + r*math.sin(math.radians(a)))*S)
           for a in [x/2 for x in range(-70, 71)]]
    stroke(pts, w, wave)

img = img.resize((1024, 1024), Image.LANCZOS)
img.save(sys.argv[1])  # usage: python3 make_icon.py icon_1024.png
