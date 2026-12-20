"""Draws the app icon: a manuscript-style ink quill on glossy cut paper.
Usage: python3 make_icon.py icon_1024.png [--rounded]   (needs pillow and numpy)
--rounded is for macOS 15 and earlier, which show icons exactly as drawn."""
import os,sys
import numpy as np
from PIL import Image,ImageDraw,ImageFilter,ImageChops
D=os.path.dirname(os.path.abspath(__file__))
yy,xx=np.mgrid[0:1024,0:1024].astype(np.float32)
def sm(a,b,x): z=np.clip((x-a)/(b-a),0,1);return z*z*(3-2*z)
h=lambda c:np.array([int(c[i:i+2],16) for i in(1,3,5)],np.float32)
# ---- quill: keep the ink, fill the inside of the drawing with white
ink=255-np.asarray(Image.open(D+"/icon_quill.png").convert("L"),np.float32)
ink[893:]=0;ink[868:,285:]=0
solid=Image.fromarray(((ink>90)*255).astype(np.uint8));body=solid.filter(ImageFilter.MaxFilter(19));ImageDraw.floodfill(body,(0,0),128)
ins=np.asarray(body)!=128;ins=Image.fromarray((ins*255).astype(np.uint8)).filter(ImageFilter.MinFilter(21))
ins=np.maximum(np.asarray(ins.filter(ImageFilter.GaussianBlur(1.2)),np.float32),0)
al=np.maximum(ink,ins).clip(0,255);v=np.where(al>0,(252*(1-ink/255)+14*(ink/255)),14)
Q=Image.fromarray(np.dstack([v,v,v,al]).clip(0,255).astype(np.uint8),"RGBA")
bx=Image.fromarray(((al>60)*255).astype(np.uint8)).crop((0,0,1024,880)).getbbox();sc=.80;Q=Q.resize((int(1024*sc),)*2,Image.LANCZOS)
cx,cy=(bx[0]+bx[2])/2*sc,(bx[1]+bx[3])/2*sc;q=Image.new("RGBA",(1024,1024),(0,0,0,0));q.paste(Q,(int(512-cx),int(512-cy)));Q=q
w=Q.getchannel("A").crop((0,0,1024,1024)).filter(ImageFilter.MaxFilter(13)).filter(ImageFilter.GaussianBlur(1.6)).point(lambda v:min(255,max(0,int((v-70)*2.2))))
e=Image.new("RGBA",(1024,1024),(252,251,247,0));e.putalpha(w);Q=Image.alpha_composite(e,Q)
# ---- cut paper
TL,TM,TD,TX="#6CC0CC","#3A8492","#236473","#143F4C";RL,RM,RD="#F58A74","#DE4F3F","#A93226"
gr=np.asarray(Image.fromarray(np.random.RandomState(3).rand(340,340).astype(np.float32)).resize((1024,1024),Image.BICUBIC))-.5
def vg(a,b,y0=100,y1=924): k=np.clip((yy-y0)/(y1-y0),0,1)[...,None];return h(a)+(h(b)-h(a))*k
def lay(c,sd,a,b,y0=100,y1=924,sh=.42):
    """lay one sheet (sd<0 is inside) over the stack, with the shadow it casts and a lit cut edge"""
    s=np.roll(np.roll(sd,13,0),7,1);c=c*(1-sh*np.exp(-np.clip(s,0,200)/15)*(s>-60))[...,None]
    p=vg(a,b,y0,y1);p=p+(np.exp(-((sd+3)/2.4)**2)*34)[...,None];k=(1-sm(-1,1,sd))[...,None];return c*(1-k)+p*k
disc=lambda x,y,r:np.hypot(xx-x,yy-y)-r
wave=lambda base,sl,am,per,ph:(base+sl*(xx-512)+am*np.sin(xx/per+ph))-yy       # inside = below the line
def background():
    # teal sky over red hills; the hills fall to the right, against the lean of the quill
    c=vg(TL,TD);c=lay(c,wave(560,-.5,60,180,1.0)[:,::-1],RL,RD,330,924);return lay(c,wave(800,-.26,50,150,2.6)[:,::-1],RM,"#7A1E16",640,924)
# ---- glossy button
# dist = distance in from the edge of the rounded shape macOS cuts icons to (fitted to it).
# The picture itself is a full square: macOS puts icons that bring their own rounded
# corners inside a grey frame.
qx,qy=(np.maximum(np.abs(v-511.5)-130,0) for v in(xx,yy));sq=(qx**2.8+qy**2.8)**(1/2.8)
dist=np.where(sq>0,282-sq,412-np.maximum(np.abs(xx-511.5),np.abs(yy-511.5)))
dist=np.minimum(dist,412-np.maximum(np.abs(xx-511.5),np.abs(yy-511.5)));sq=-dist
gy,gx=np.gradient(sq);L=np.hypot(gx,gy)+1e-6;up=-gy/L
def lighten(c,k): return c+(255-c)*k[...,None]
def build(c,rounded=False):
    c=c+(gr*9)[...,None];im=Image.fromarray(c.clip(0,255).astype(np.uint8)).convert("RGBA")
    a=ImageChops.offset(Q.getchannel("A"),10,16).filter(ImageFilter.GaussianBlur(10)).point(lambda v:int(v*.42));s=Image.new("RGBA",(1024,1024),(6,18,24,0));s.putalpha(a)
    im=Image.alpha_composite(Image.alpha_composite(im,s),Q);c=np.asarray(im.convert("RGB"),np.float32);qa=np.asarray(Q.getchannel("A"),np.float32)/255
    # domed body: edges fall away dark, light collects along the bottom like glass
    c=c*(1-.50*np.exp(-np.clip(dist,0,400)/20)*(.35+.65*np.clip(-up,0,1)))[...,None]
    c=lighten(c,(.34*np.exp(-((yy-900)/75)**2)*np.exp(-((xx-512)/300)**2)*sm(8,40,dist)*(1-.7*qa)))
    # hard-edged reflection over the top, brightest at the rim
    e=((xx-512)/640)**2+((yy-40)/388)**2;g=(1-sm(.975,1.0,e))*sm(15,20,dist);g*=.50-.36*np.clip((yy-115)/310,0,1);c=lighten(c,g*(1-.45*qa))
    c=lighten(c,.95*np.exp(-((dist-7)/3.2)**2)*np.clip(up,0,1)**1.5);c=lighten(c,.45*np.exp(-((dist-8)/4)**2)*np.clip(-up,0,1)**3)
    k=np.exp(-((dist-1)/2.2)**2);c=c*(1-.35*k)[...,None]
    im=Image.fromarray(c.clip(0,255).astype(np.uint8))
    if not rounded: return im.crop((100,100,924,924)).resize((1024,1024),Image.LANCZOS)
    # macOS 15 and earlier don't shape icons: bring the rounded corners, margin and shadow
    m=Image.fromarray((sm(-.7,.7,dist)*255).astype(np.uint8));s=ImageChops.offset(m,0,10).filter(ImageFilter.GaussianBlur(10)).point(lambda v:int(v*.3))
    out=Image.new("RGBA",(1024,1024),(0,0,0,0));out.putalpha(s);im=im.convert("RGBA");im.putalpha(m);return Image.alpha_composite(out,im)
if __name__=="__main__": build(background(),"--rounded" in sys.argv).save(sys.argv[1])
