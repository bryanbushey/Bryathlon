import math,json
rows=[l.split() for l in open('strip.txt')]
lum=[list(map(float,r[:96])) for r in rows];fr=[tuple(map(float,r[96:])) for r in rows];n=len(rows)
G0="""0 87 135|50 89 137|100 90 139|150 91 140|200 92 141|230 93 142|257 100 152|275 92 145|300 94 139|325 97 134|350 98 134|375 97 134|400 98 134.5|420 92 132|450 97 135|475 99 136|500 98 136|525 99 133|550 99 134|575 98 132|600 96 133|625 91 135|640 89 134|650 89 132|675 91 131|700 90 131|725 94 135|740 97 138|760 99 136|775 98 132|800 97 134|850 96 134|875 96 132|900 96 128|925 96 130|950 93 138|965 92 140|1000 93 134|1025 94 128|1050 96 127|1075 99 129|1100 100 129|1125 100 130|1150 99 130|1175 98 130|1200 100 132|1225 100 130|1250 101 133|1275 104 138|1300 105 138|1325 106 140|1350 102 132|1375 98 130|1400 95 127|1425 93 136|1450 91 136|1500 92 135|1550 94 136|1575 95 137|1590 96 146|1600 95 148|1610 94 140|1625 93 135|1650 92 132|1675 93 132|1700 95 133|1750 99 135|1775 101 136|1800 102 136|1825 102 137|1850 101 136|1875 98 133|1900 96 132|1925 94 134|1950 92 134|1975 90 132|2000 87 134|2050 84 134|2100 82 132|2125 82 131|2150 83 130|2200 85 129|2250 85 130|2300 86 132|2350 86 134|2374 87 135"""
G=[tuple(map(float,x.split())) for x in G0.split('|')]
def gi(s,k):
    for a,b in zip(G,G[1:]):
        if a[0]<=s<=b[0]: return ((a[k]+(b[k]-a[k])*(s-a[0])/(b[0]-a[0]))-114)/4
    return (G[-1][k]-114)/4
R=9
def track(k):
    sg=-1 if k==1 else 1
    cost=[];
    for s in range(n):
        g=gi(s,k);c=[]
        for d in range(-R,R+1):
            j=int(round((g+d*.25+12)/.25-.5));j=min(max(j,3),92)
            inner=(lum[s][j-3*sg if 0 else j+(-sg)*3]+lum[s][j-sg*2 if 0<=j-sg*2<96 else j])/2
            v=max(lum[s][j],0)-inner            # rises stepping outward from asphalt
            c.append(-min(v,70)+abs(d)*2.2)
        cost.append(c)
    m=2*R+1;D=[cost[0]];B=[]
    for s in range(1,n):
        dg=(gi(s,k)-gi(s-1,k))*4
        row=[];b=[]
        for i in range(m):
            best=min(((D[-1][p]+25*abs(i-p+0),p) for p in range(max(0,i-2),min(m,i+3))))
            row.append(best[0]+cost[s][i]);b.append(best[1])
        D.append(row);B.append(b)
    i=min(range(m),key=lambda q:D[-1][q]);path=[i]
    for b in reversed(B): i=b[i];path.append(i)
    path.reverse();return [gi(s,k)+(p-R)*.25 for s,p in enumerate(path)]
def sm(a,w):
    m=len(a);return [sum(a[(i+q)%m]*(w+1-abs(q)) for q in range(-w,w+1))/((w+1)**2) for i in range(m)]
Lf,Rt=sm(track(1),5),sm(track(2),5)
w=[b-a for a,b in zip(Lf,Rt)];c=[(a+b)/2 for a,b in zip(Lf,Rt)]
for s in range(0,n,50): print(s,round(Lf[s],1),round(Rt[s],1),round(w[s],1),end=' | ')
P=[(fr[s][0]+fr[s][2]*c[s],fr[s][1]+fr[s][3]*c[s]) for s in range(n)]
X=sm([p[0] for p in P[:]],4) if 0 else None
# smooth (closed) positions with a gaussian-ish kernel, then resample
def smc(v):
    return sm(sm(v,6),6)
px,pz=smc([p[0] for p in P]),smc([p[1] for p in P])
cum=[0]
for i in range(n): cum.append(cum[-1]+math.dist((px[i],pz[i]),(px[(i+1)%n],pz[(i+1)%n])))
L=cum[-1];N=round(L/12);pts=[];wd=[]
i=0
for k in range(N):
    t=k*L/N
    while cum[i+1]<t:i+=1
    f=(t-cum[i])/(cum[i+1]-cum[i]);q=(i+1)%n
    pts.append((px[i]+(px[q]-px[i])*f,pz[i]+(pz[q]-pz[i])*f))
open('c1.txt','w').write('\n'.join('%.2f %.2f'%p for p in pts))
print('\nL',L,N,pts[0])
hw=[]
for k in range(95):
    i=min(range(n),key=lambda q:abs(cum[q]-k*25)); hw.append(w[i]/2)
json.dump({'pts':pts,'half':hw,'L':L},open('track.json','w'))
