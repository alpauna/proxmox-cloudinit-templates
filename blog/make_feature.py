#!/usr/bin/env python3
"""Feature image (1200x630) in the Als How To card style + template->clones motif."""
from PIL import Image, ImageDraw, ImageFont
ORANGE=(0xE1,0x76,0x50); CHAR=(0x22,0x27,0x2D); GRID=(0x2B,0x31,0x38)
WHITE=(255,255,255); MUTED=(0x8A,0x95,0xA0); PANEL=(0x2E,0x35,0x3D); GREEN=(0x6F,0xCF,0x97)
B="/usr/share/fonts/opentype/urw-base35/NimbusSans-Bold.otf"
R="/usr/share/fonts/opentype/urw-base35/NimbusSans-Regular.otf"
M="/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf"
W,H=1200,630
f=lambda p,s: ImageFont.truetype(p,s)

im=Image.new("RGB",(W,H),CHAR); d=ImageDraw.Draw(im)
for i in range(0,W,48): d.line([(i,0),(i,H)],fill=GRID)
for j in range(0,H,48): d.line([(0,j),(W,j)],fill=GRID)
d.rectangle([0,0,18,H],fill=ORANGE)
# monogram + brand
d.rounded_rectangle([88,60,176,148],radius=19,fill=ORANGE)
fa=f(B,63); bb=d.textbbox((0,0),"A",font=fa)
d.text((132-(bb[2]-bb[0])/2-bb[0],104-(bb[3]-bb[1])/2-bb[1]),"A",font=fa,fill=WHITE)
d.text((200,80),"Als How To",font=f(B,50),fill=WHITE)
# title (left column, must end before x=660)
LEFT_MAX=650
y=205; ft=f(B,56)
for ln in ["Proxmox Cloud-Init","Templates","Done Right"]:
    assert d.textlength(ln,font=ft)<=LEFT_MAX-88, ln
    d.text((88,y),ln,font=ft,fill=WHITE); y+=68
tag=f(R,25); tl="Ansible · SSH keys only · unique machine-id"
assert d.textlength(tl,font=tag)<=LEFT_MAX-88+20
d.text((88,y+16),tl,font=tag,fill=ORANGE)
d.rectangle([88,H-104,1112,H-98],fill=ORANGE)
d.text((88,H-78),"alshowto.com",font=f(B,32),fill=MUTED)

# motif (right column x 700..1140): template -> 3 clones, each unique
mono=f(M,17); lab=f(B,21)
tx,ty,tw,th=708,262,150,72
cx,cw,ch=930,206,70
rows=[150,262,374]
clones=[("02f8ee1a","192.168.1.42"),("d0d91a5a","192.168.1.41"),("7c3b90e4","192.168.1.57")]
jx=tx+tw+34
d.line([(tx+tw,ty+th/2),(jx,ty+th/2)],fill=ORANGE,width=3)
d.line([(jx,rows[0]+ch/2),(jx,rows[-1]+ch/2)],fill=ORANGE,width=3)
for ry,(mid,ip) in zip(rows,clones):
    my=ry+ch/2
    d.line([(jx,my),(cx-12,my)],fill=ORANGE,width=3)
    d.polygon([(cx-13,my-7),(cx-13,my+7),(cx-1,my)],fill=ORANGE)
    d.rounded_rectangle([cx,ry,cx+cw,ry+ch],radius=10,fill=PANEL,outline=MUTED,width=2)
    d.text((cx+14,ry+12),"machine-id "+mid[:6],font=mono,fill=GREEN)
    d.text((cx+14,ry+40),ip,font=mono,fill=WHITE)
d.rounded_rectangle([tx,ty,tx+tw,ty+th],radius=10,fill=PANEL,outline=ORANGE,width=3)
d.text((tx+tw/2,ty+25),"template",font=lab,fill=WHITE,anchor="mm")
d.text((tx+tw/2,ty+51),"sealed",font=mono,fill=MUTED,anchor="mm")
d.text((cx+cw/2,rows[-1]+ch+26),"every clone unique",font=f(R,20),fill=MUTED,anchor="mm")
im.save("feature-proxmox-cloudinit-template.png",optimize=True)
print("ok")
