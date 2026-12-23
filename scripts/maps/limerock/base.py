import os,struct,array,math,re
b=open('web/dem.tif','rb').read();o=struct.unpack('<I',b[4:8])[0];n=struct.unpack('<H',b[o:o+2])[0];t={}
for i in range(n):
    tag,ty,c,v=struct.unpack('<HHII',b[o+2+12*i:o+14+12*i]);t[tag]=(ty,c,v)
offs=struct.unpack('<130I',b[t[324][2]:t[324][2]+520]);W=1560;nx=13
def D(x,z):
    i=int(x+960);j=int(z+500);k=j//128*nx+i//128;return struct.unpack('<f',b[offs[k]+((j%128)*128+i%128)*4:][:4])[0]
P=[tuple(map(float,l.split())) for l in open('c1.txt')]
s=open(os.path.join(os.path.dirname(os.path.abspath(__file__)),'../../../Sources/TrainerCore/LimeRockData.swift')).read()
el=[float(x) for x in re.findall(r'[\d.]+',s[s.index('elevation: [Double] = [')+24:])]
Q=P+[P[0]];cum=[0]
for a,q in zip(Q,Q[1:]):cum.append(cum[-1]+math.dist(a,q))
def at(d):
    i=max(k for k in range(len(P)) if cum[k]<=d);f=(d-cum[i])/(cum[i+1]-cum[i]);return tuple(Q[i][k]+(Q[i+1][k]-Q[i][k])*f for k in(0,1))
r=[D(*at(i*cum[-1]/len(el)))-e/.3048 for i,e in enumerate(el)]
r2=sorted(r);m=r2[len(r)//2];print(round(m,2));import sys
print('resid m',[round((x-m)*.3048,2) for x in r],file=sys.stderr)
