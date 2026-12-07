import AppKit
import simd

private extension Data {
    func u16(_ i:Int) -> Int { Int(self[i])*256+Int(self[i+1]) }
    func u32(_ i:Int) -> Int { u16(i)*65536+u16(i+2) }
    func fixed(_ i:Int) -> Double { Double(Int32(bitPattern:UInt32(u32(i))))/65536 }
    func label(_ i:Int) -> String { String(decoding:self[i..<i+4],as:UTF8.self) }
    mutating func word(_ n:Int) { append(UInt8(truncatingIfNeeded:n>>8)); append(UInt8(truncatingIfNeeded:n)) }
    mutating func long(_ n:Int) { word(n>>16); word(n) }
    mutating func aligned() { while count%4 != 0 { append(0) } }
    mutating func setLong(_ offset:Int, _ n:Int) {
        var value=Data(); value.long(n); replaceSubrange(offset..<offset+4,with:value)
    }
}

struct YellowICC {
    typealias V = SIMD3<Double>
    struct Node { let center: V, logGain: V }
    private let header: Data, tags: [String:Data], matrix: simd_double3x3
    private let decode: [(Double)->Double]
    private let space: CGColorSpace
    private static let invalid = ScaleFailure(text:L("当前描述文件不是可读取的 RGB 矩阵显示器描述文件。请先恢复该屏原始 ICC。"))

    init(_ data: Data) throws {
        guard data.count>=132,data.label(12)=="mntr",data.label(16)=="RGB ",data.label(20)=="XYZ ",
              data.label(36)=="acsp",data.u32(128)<512,132+12*data.u32(128)<=data.count,
              let space=CGColorSpace(iccData:data as CFData) else { throw Self.invalid }
        var tags=[String:Data]()
        for i in 0..<data.u32(128) {
            let s=132+i*12, o=data.u32(s+4), n=data.u32(s+8)
            guard n>=8,o+n<=data.count else { throw Self.invalid }
            tags[data.label(s)] = data.subdata(in:o..<o+n)
        }
        guard !tags.keys.contains(where:{ $0.hasPrefix("A2B") || $0.hasPrefix("B2A") || $0.hasPrefix("D2B") || $0.hasPrefix("B2D") }) else { throw Self.invalid }
        let columns = try ["r","g","b"].map { key -> V in
            guard let t=tags[key+"XYZ"],t.count>=20,t.label(0)=="XYZ " else { throw Self.invalid }
            return .init(t.fixed(8),t.fixed(12),t.fixed(16))
        }
        let m=simd_double3x3(columns:(columns[0],columns[1],columns[2]))
        guard abs(m.determinant)>0.001,columns.allSatisfy({$0.y>0}) else { throw Self.invalid }
        decode = try ["rTRC","gTRC","bTRC"].map { key in
            guard let t=tags[key],t.count>=12 else {throw Self.invalid}
            if t.label(0)=="para",t.u16(8)==0,t.count>=16,t.fixed(12)>0 {
                let gamma=t.fixed(12); return {pow($0,gamma)}
            }
            if t.label(0)=="curv" {
                let n=t.u32(8)
                guard n<=65536,12+2*n<=t.count else {throw Self.invalid}
                if n==0 {return {$0}}
                if n==1,t.u16(12)>0 {let gamma=Double(t.u16(12))/256; return {pow($0,gamma)}}
                if n>1 {
                    let values=(0..<n).map{ Double(t.u16(12+2*$0))/65535 }
                    guard zip(values,values.dropFirst()).allSatisfy({ $0 <= $1 }) else {throw Self.invalid}
                    return { x in let f=x*Double(n-1),i=Int(f); return values[i]+(f-Double(i))*(values[min(n-1,i+1)]-values[i]) }
                }
            }
            throw Self.invalid
        }
        header=data.prefix(128); self.tags=tags; self.matrix=m; self.space=space
    }

    func nodes(from sample: ProfileSamples) throws -> [Node] {
        guard sample.page == .training,sample.pairs.count==ProfileSwatch.training.count else {throw Self.invalid}
        let srgb=CGColorSpace(name:CGColorSpace.sRGB)!
        return try zip(ProfileSwatch.training,sample.pairs).map { swatch,pair in
            let x=swatch.rgb
            guard let code=CGColor(colorSpace:srgb,components:[x.x,x.y,x.z,1])?
                .converted(to:space,intent:.relativeColorimetric,options:nil)?.components else {throw Self.invalid}
            let ref=pair.reference.rgb.linearChannels, target=pair.target.rgb.linearChannels
            var gain=V.zero
            for i in 0..<3 { gain[i]=log(max(ref[i],1e-6)/max(target[i],1e-6)) }
            gain -= V(repeating:(gain.x+gain.y+gain.z)/3)
            return Node(center:V(decode[0](code[0]),decode[1](code[1]),decode[2](code[2])),logGain:gain)
        }
    }

    func corrected(_ x:V, nodes:[Node]) -> V {
        let hi=max(x.x,x.y)
        guard hi>0.015 else {return x}
        func smooth(_ v:Double) -> Double { let t=min(1,max(0,v)); return t*t*(3-2*t) }
        let gate=smooth(((min(x.x,x.y)-x.z)/hi-0.10)/0.38)*smooth((min(x.x,x.y)/hi-0.38)/0.27)
        guard gate>0 else {return x}
        var offset=V.zero, total=0.0
        for node in nodes {
            let weight=exp(-simd_length_squared(x-node.center)/0.045)
            offset += weight*node.logGain; total += weight
        }
        guard total>0.0001 else {return x}
        offset *= 0.85*gate*min(1,total)/total
        var output=x
        for i in 0..<3 { output[i] *= exp(min(0.22,max(-0.22,offset[i]))) }
        let y=V(matrix[0].y,matrix[1].y,matrix[2].y)
        output *= simd_dot(x,y)/max(1e-10,simd_dot(output,y))
        let step=output-x
        var scale=1.0
        for i in 0..<3 where step[i]>0 {scale=min(scale,(1-x[i])/step[i])}
        return x+scale*step
    }

    func make(nodes:[Node], name:String) -> Data {
        let unit=65535.0/32768.0
        func curves(_ mode:Int) -> Data {
            var block=Data()
            for f in decode {
                var curve=Data("curv".utf8); curve.long(0)
                if mode==0 {curve.long(0)} else {
                    let n=4097; curve.long(n)
                    for i in 0..<n {
                        let x=Double(i)/Double(n-1)
                        var value=f(x)
                        if mode<0 {
                            var lo=0.0,hi=1.0
                            for _ in 0..<21 {let mid=(lo+hi)/2; if f(mid)<x {lo=mid} else {hi=mid}}
                            value=(lo+hi)/2
                        }
                        curve.word(Int((min(1,max(0,value))*65535).rounded()))
                    }
                }
                curve.aligned(); block.append(curve)
            }
            return block
        }
        func lut(_ backward:Bool) -> Data {
            var tag=Data((backward ? "mBA " : "mAB ").utf8); tag.long(0)
            tag.append(contentsOf:[3,3,0,0]); tag.append(Data(count:20))
            func add(_ field:Int,_ data:Data) {tag.aligned(); tag.setLong(field,tag.count); tag.append(data)}
            add(12,curves(0))
            let m=backward ? matrix.inverse*unit : matrix*(1/unit)
            var mat=Data()
            for r in 0..<3 {for c in 0..<3 {mat.long(Int((m[c][r]*65536).rounded()))}}
            mat.append(Data(count:12)); add(16,mat); add(20,curves(0))
            let n=33
            var grid=Data([UInt8(n),UInt8(n),UInt8(n)]); grid.append(Data(count:13))
            grid.append(contentsOf:[2,0,0,0]); grid.reserveCapacity(20+n*n*n*6)
            for r in 0..<n { for g in 0..<n { for b in 0..<n {
                let x=V(Double(r),Double(g),Double(b))/Double(n-1)
                var y=x
                if backward {y=corrected(x,nodes:nodes)}
                else {
                    for _ in 0..<6 {
                        let e=x-corrected(y,nodes:nodes)
                        if simd_length_squared(e)<1e-12 {break}
                        y=simd_clamp(y+e,.zero,V(repeating:1))
                    }
                }
                for i in 0..<3 {grid.word(Int((min(1,max(0,y[i]))*65535).rounded()))}
            }}}
            add(24,grid); add(28,curves(backward ? -1 : 1))
            return tag
        }
        var out=header
        out.setLong(8,0x04300000); out.replaceSubrange(84..<100,with:Data(count:16))
        var entries=[String:Data]()
        for key in ["wtpt","bkpt","chad","vcgt","cprt","lumi","meas","tech"] { entries[key]=tags[key] }
        let title=name.data(using:.utf16BigEndian)!
        var desc=Data("mluc".utf8); desc.long(0);desc.long(1);desc.long(12)
        desc.append(Data("enUS".utf8));desc.long(title.count);desc.long(28);desc.append(title)
        entries["desc"]=desc
        // All three rendering intents share the same measured local correction.
        let forward=lut(false),backward=lut(true)
        for i in 0...2 { entries["A2B\(i)"]=forward;entries["B2A\(i)"]=backward }
        out.long(entries.count); out.append(Data(count:12*entries.count))
        var locations=[Data:Int]()
        for (i,key) in entries.keys.sorted().enumerated() {
            let data=entries[key]!
            let pos:Int
            if let saved=locations[data] {pos=saved} else {out.aligned();pos=out.count;out.append(data);locations[data]=pos}
            let t=132+12*i; out.replaceSubrange(t..<t+4,with:Data(key.utf8));out.setLong(t+4,pos);out.setLong(t+8,data.count)
        }
        out.aligned();out.setLong(0,out.count)
        return out
    }

    func check(_ data: Data) throws {
        guard let result=CGColorSpace(iccData:data as CFData) else {throw ScaleFailure(text:L("ColorSync 无法读取新 ICC。"))}
        var yellowMove=0.0
        for swatch in ProfileSwatch.validation {
            let x=swatch.rgb
            guard let c=CGColor(colorSpace:space,components:[x.x,x.y,x.z,1])?
                .converted(to:result,intent:.relativeColorimetric,options:nil)?.components else {throw Self.invalid}
            let difference=simd_length(V(c[0],c[1],c[2])-x)
            if swatch.group == .yellow {yellowMove=max(yellowMove,difference)}
            else if difference>0.012 {throw ScaleFailure(text:L("ColorSync 转换会改变保护色，已中止试用。"))}
        }
        guard yellowMove>0.002 else {throw ScaleFailure(text:L("ColorSync 中的黄色变动不足，保留当前描述文件。"))}
    }
}
