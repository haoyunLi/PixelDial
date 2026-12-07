import CoreGraphics

/// Shape in camera pixels with translation, image roll and uniform scale removed.
struct CameraViewShape {
    let aspect: Double, shear: Double, perspective: Double
    func matches(_ other: Self) -> Bool {
        abs(aspect-other.aspect)<0.17 && abs(shear-other.shear)<0.16 && abs(perspective-other.perspective)<0.16
    }
}

struct MarkerPlane {
    let shape: CameraViewShape
    private let a,b,d: CGPoint, h,k: Double
    private let width: Double, height: Double, units: Double

    /// Corners are normalized Vision coordinates in TL, TR, BR, BL order.
    init(_ a:CGPoint,_ b:CGPoint,_ c:CGPoint,_ d:CGPoint,units:Double,image:CGImage) throws {
        let w=Double(image.width), ht=Double(image.height)
        func vector(_ p:CGPoint,_ q:CGPoint)->CGVector {.init(dx:(q.x-p.x)*w,dy:(q.y-p.y)*ht)}
        func length(_ v:CGVector)->Double {hypot(v.dx,v.dy)}
        let top=vector(a,b),bottom=vector(d,c),left=vector(a,d),right=vector(b,c)
        let t=length(top),bt=length(bottom),l=length(left),r=length(right)
        guard min(t/units,bt/units,l,r)>=24 else {throw ScaleFailure(text:L("方码太小，请靠近一些。"))}
        let shear=(top.dx*left.dx+top.dy*left.dy)/(t*l)
        let aspect=(t+bt)/(units*(l+r))
        guard abs(shear)<0.72,(0.43...2.3).contains(aspect) else {throw ScaleFailure(text:L("拍摄角度过斜，请稍微正对屏幕。"))}
        shape = .init(aspect:log(aspect),shear:shear,perspective:log(l/r))
        let dx1=b.x-c.x,dx2=d.x-c.x,dx3=a.x-b.x+c.x-d.x
        let dy1=b.y-c.y,dy2=d.y-c.y,dy3=a.y-b.y+c.y-d.y
        let den=dx1*dy2-dx2*dy1
        guard abs(den)>1e-7 else {throw ScaleFailure(text:L("方码位置无法定位。"))}
        self.h=(dx3*dy2-dx2*dy3)/den;self.k=(dx1*dy3-dx3*dy1)/den
        self.a=a;self.b=b;self.d=d;self.units=units;self.width=w;self.height=ht
    }

    func projected(_ x:Double,_ v:Double) -> CGPoint {
        let u=x/units,z=1+h*u+k*v
        return .init(x:(a.x+(b.x*(1+h)-a.x)*u+(d.x*(1+k)-a.x)*v)/z,
                     y:1-(a.y+(b.y*(1+h)-a.y)*u+(d.y*(1+k)-a.y)*v)/z)
    }

    func region(x:Double,y:Double,half:Double) throws -> (CGPoint,Int) {
        let center=projected(x,y)
        let ring=[projected(x-half,y-half),projected(x+half,y-half),projected(x+half,y+half),projected(x-half,y+half)]
        var distance=Double.infinity
        for i in ring.indices {
            let p=ring[i],q=ring[(i+1)%4],dx=(q.x-p.x)*width,dy=(q.y-p.y)*height
            let edge=hypot(dx,dy)
            guard p.x.isFinite,p.y.isFinite,(0...1).contains(p.x),(0...1).contains(p.y),edge>1 else {throw ScaleFailure(text:L("取样区域已离开画面或太小。"))}
            distance=min(distance,abs(dx*(p.y-center.y)*height-dy*(p.x-center.x)*width)/edge)
        }
        // The square is wholly inside the central patch quadrilateral even under roll.
        let radius=min(16,Int(distance/1.415))
        guard radius>=3 else {throw ScaleFailure(text:L("色块像素不足，请靠近一些。"))}
        return (center,radius)
    }
}
