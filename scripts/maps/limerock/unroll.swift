import AppKit
// unroll ortho along a centreline file (x z per line, closed) -> strips; args: centre.txt outprefix halfwidth
let a=CommandLine.arguments
let im=NSBitmapImageRep(data:try! Data(contentsOf:URL(fileURLWithPath:"web/ortho.jpg")))!.cgImage!
let IW=im.width,IH=im.height
var px=[UInt8](repeating:0,count:IW*IH*4)
CGContext(data:&px,width:IW,height:IH,bitsPerComponent:8,bytesPerRow:IW*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!.draw(im,in:CGRect(x:0,y:0,width:IW,height:IH))
func col(_ x:Double,_ z:Double)->(Double,Double,Double){let i=min(max(Int((x+700)/0.25),0),IW-1),j=min(max(Int((z+230)/0.25),0),IH-1);let k=(j*IW+i)*4;return(Double(px[k]),Double(px[k+1]),Double(px[k+2]))}
let pts=try! String(contentsOfFile:a[1],encoding:.utf8).split(separator:"\n").map{$0.split(separator:" ").map{Double($0)!}}
// catmull-rom dense
var d:[(Double,Double)]=[];let n=pts.count
for i in 0..<n{let p=[pts[(i-1+n)%n],pts[i],pts[(i+1)%n],pts[(i+2)%n]]
 for s in 0..<24{let t=Double(s)/24;func c(_ k:Int)->Double{0.5*(2*p[1][k]+(-p[0][k]+p[2][k])*t+(2*p[0][k]-5*p[1][k]+4*p[2][k]-p[3][k])*t*t+(-p[0][k]+3*p[1][k]-3*p[2][k]+p[3][k])*t*t*t)};d.append((c(0),c(1)))}}
d.append(d[0]);var cum=[0.0];for i in 1..<d.count{cum.append(cum[i-1]+hypot(d[i].0-d[i-1].0,d[i].1-d[i-1].1))}
let L=cum.last!;print("length",L)
func at(_ s0:Double)->(Double,Double,Double,Double){var s=s0.truncatingRemainder(dividingBy:L);if s<0{s+=L};var lo=0,hi=cum.count-1;while hi-lo>1{let m=(lo+hi)/2;if cum[m]<=s{lo=m}else{hi=m}}
 let f=(s-cum[lo])/max(cum[hi]-cum[lo],1e-9);return(d[lo].0+(d[hi].0-d[lo].0)*f,d[lo].1+(d[hi].1-d[lo].1)*f,0,0)}
func fr(_ s:Double)->(x:Double,z:Double,rx:Double,rz:Double){let p=at(s),u=at(s-3),v=at(s+3);let dx=v.0-u.0,dz=v.1-u.1,l=hypot(dx,dz);return(p.0,p.1,-dz/l,dx/l)} // right of travel
let hw=Double(a[3])!,M=0.25,per=400.0,rows=3
if a.count>4{var out="";for s in 0..<Int(L){let f=fr(Double(s));out+=(0..<96).map{j in let lat=(Double(j)+0.5)*0.25-12;let q=col(f.x+f.rx*lat,f.z+f.rz*lat);return String(Int(q.0+q.1+q.2)/3)}.joined(separator:" ")+" \(f.x) \(f.z) \(f.rx) \(f.rz)\n"};try! out.write(toFile:a[4],atomically:true,encoding:.utf8);exit(0)}
for img in 0..<2{let W=Int(per/M),R=Int(2*hw/M),H=(R+14)*rows
 let c=CGContext(data:nil,width:W,height:H,bitsPerComponent:8,bytesPerRow:W*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
 let b=c.data!.assumingMemoryBound(to:UInt8.self)
 for r in 0..<rows{let s0=Double(img*rows+r)*per
  for i in 0..<W{let f=fr(s0+Double(i)*M);for j in 0..<R{let lat=(Double(j)+0.5)*M-hw;let q=col(f.x+f.rx*lat,f.z+f.rz*lat);let k=((r*(R+14)+14+j)*W+i)*4;b[k]=UInt8(q.0);b[k+1]=UInt8(q.1);b[k+2]=UInt8(q.2)}}
  NSGraphicsContext.current=NSGraphicsContext(cgContext:c,flipped:false)
  for t in stride(from:0.0,to:per,by:50){("\(Int(s0+t))" as NSString).draw(at:NSPoint(x:t/M,y:Double(H-r*(R+14)-13)),withAttributes:[.font:NSFont.systemFont(ofSize:11),.foregroundColor:NSColor.yellow])
   c.setFillColor(NSColor.yellow.cgColor);c.fill(CGRect(x:t/M,y:Double(H-(r+1)*(R+14)),width:1,height:Double(R)*0.06));for m in stride(from:-hw,through:hw,by:5){c.fill(CGRect(x:t/M,y:Double(H-r*(R+14)-14)-(m+hw)/M,width:m==0 ? 10:4,height:1))}}}
 try! NSBitmapImageRep(cgImage:c.makeImage()!).representation(using:.jpeg,properties:[.compressionFactor:0.9])!.write(to:URL(fileURLWithPath:"\(a[2])\(img).jpg"))}
