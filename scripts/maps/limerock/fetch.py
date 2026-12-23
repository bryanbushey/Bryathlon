# usage: fetch.py service x0 z0 x1 z1 width out [fmt] ; local metres -> web mercator export
import math,sys,subprocess
LAT0,LON0=41.9285995,-73.3810094
KX=111320*math.cos(math.radians(LAT0));KZ=110540
def merc(x,z):
    lat=LAT0-z/KZ;lon=LON0+x/KX
    return lon*20037508.342789244/180, math.log(math.tan(math.pi/4+math.radians(lat)/2))*6378137
if __name__=='__main__':
    s,x0,z0,x1,z1,w,out=sys.argv[1],*map(float,sys.argv[2:7]),sys.argv[7]
    h=round(w*(z1-z0)/(x1-x0));a=merc(x0,z1);b=merc(x1,z0)
    fmt=sys.argv[8] if len(sys.argv)>8 else 'jpg'
    q=f"bbox={a[0]},{a[1]},{b[0]},{b[1]}&bboxSR=3857&imageSR=3857&size={int(w)},{h}&format={'tiff&pixelType=F32' if fmt=='tiff' else 'jpg&bandIds=0,1,2&compressionQuality=92'}&interpolation=RSP_BilinearInterpolation&adjustAspectRatio=false&f=image"
    base=s if s.startswith('http') else 'https://cteco.uconn.edu/ctraster/rest/services/'+s+'/ImageServer'
    subprocess.run(['curl','-sS','-m','100','--retry','2','-o',out,base+'/exportImage?'+q],check=True)
