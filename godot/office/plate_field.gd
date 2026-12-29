extends RefCounted
## Displacement field in the original coordinates of one office quadrant.
## X and Z are the two shared edges. The common centre prevents gaps at
## the four-way intersection, including when only three arms remain.
const ZERO := Transform3D(Basis(Vector3.ZERO,Vector3.ZERO,Vector3.ZERO),Vector3.ZERO)
const WIDTH := Vector2(6.5,5.25)
var pose := Transform3D.IDENTITY
var edge := Vector2.ZERO
var rim := Vector2.ZERO
var active := false
var margin := 0.
var dx := ZERO
var dz := ZERO
var corner := ZERO
var _last_x := Vector3.ZERO
var _last_z := Vector3.ZERO
var _last_c := Vector3.ZERO

# A delta is an affine displacement, not a pose. Apply it to a point,
# including its translation, before weighting by distance to the joint.
static func _delta(relative: Transform3D) -> Transform3D:
	var r := relative.basis
	return Transform3D(Basis(r.x-Vector3.RIGHT,r.y-Vector3.UP,r.z-Vector3.BACK),relative.origin)

# Return true if a collision proxy has moved far enough to warrant an
# update. Compare against the last committed shape, not the previous tick.
func resolve(x: RefCounted,z: RefCounted,d: RefCounted,hub: Vector3,extent: Vector3) -> bool:
	var was_active := active
	if edge.is_zero_approx() and rim.is_zero_approx():
		if not active: return false
		active = false
		margin = 0.
		dx = ZERO
		dz = ZERO
		corner = ZERO
	else:
		var inv := pose.inverse()
		var xp: Transform3D = x.pose
		var zp: Transform3D = z.pose
		# The centre and rim share the same unweighted displacement.
		var rx := _delta(inv*xp)
		var rz := _delta(inv*zp)
		var sx := .5*rim.x
		var sz := .5*rim.y
		dx = Transform3D(rx.basis*sx,rx.origin*sx) if sx>0. else ZERO
		dz = Transform3D(rz.basis*sz,rz.origin*sz) if sz>0. else ZERO
		# Central node shares only the connected component. An indirect
		# path can carry the corner even when one edge has pulled apart.
		var xe: Vector2 = x.edge
		var ze: Vector2 = z.edge
		var de: Vector2 = d.edge
		var wd := maxf(minf(edge.x,xe.y),minf(edge.y,ze.x))
		# The diagonal reaches the X neighbour by crossing a Z edge,
		# and vice versa. Do not average in an isolated fourth patch.
		var wx := maxf(edge.x,minf(wd,de.y))
		var wz := maxf(edge.y,minf(wd,de.x))
		var total := 1.+wx+wz+wd
		var rd := _delta(inv*d.pose) if wd>0. else ZERO
		wx /= total
		wz /= total
		wd /= total
		corner = Transform3D(Basis(rx.basis.x*wx+rz.basis.x*wz+rd.basis.x*wd,
			rx.basis.y*wx+rz.basis.y*wz+rd.basis.y*wd,
			rx.basis.z*wx+rz.basis.z*wz+rd.basis.z*wd),rx.origin*wx+rz.origin*wz+rd.origin*wd)
		# Bound all vertices conservatively, including walls one storey
		# below the slab. Only the inner bay enters the blend.
		var reach := 0.
		for i in 3:
			var m := dx if i==0 else (dz if i==1 else corner)
			var slope := m.basis.x.length()*WIDTH.x+m.basis.y.length()*4.+m.basis.z.length()*WIDTH.y
			reach = maxf(reach,(m*hub).length()+slope)
		active = reach>.0001
		margin = reach if active else 0.
	var px := dx*(hub+Vector3(0.,0.,extent.z))
	var pz := dz*(hub+Vector3(extent.x,0.,0.))
	var pc := corner*hub
	if was_active==active and maxf(pc.distance_squared_to(_last_c),
		maxf(px.distance_squared_to(_last_x),pz.distance_squared_to(_last_z)))<.0016: return false
	_last_x = px
	_last_z = pz
	_last_c = pc
	return true

var grid := PackedVector3Array()
var accumulated := 0.

func _grid_sample(p: Vector3) -> Transform3D:
	var x := clampf(p.x/6.5+2.,0.,4.)
	var z := clampf(p.z/5.25+2.,0.,4.)
	var a := mini(3,int(x))
	var b := mini(3,int(z))
	var i := a+b*5
	x -= a
	z -= b
	var u := x
	var v := z
	var lo := grid[i].lerp(grid[i+1],u)
	var hi := grid[i+5].lerp(grid[i+6],u)
	var dx := (grid[i+1]-grid[i]).lerp(grid[i+6]-grid[i+5],v)/6.5
	var dz := (hi-lo)/5.25
	var basis := Basis(Vector3.RIGHT+dx,Vector3.UP,Vector3.BACK+dz)
	return Transform3D(basis if basis.determinant()>.001 else Basis.IDENTITY,p+lo.lerp(hi,v))

func project(p: Vector3) -> Vector3:
	if grid:
		# Same bilinear interpolant as _grid_sample without its Jacobian.
		var x := clampf(p.x/6.5+2.,0.,4.)
		var z := clampf(p.z/5.25+2.,0.,4.)
		var a := mini(3,int(x))
		var b := mini(3,int(z))
		var i := a+b*5
		x -= a
		z -= b
		var lo := grid[i].lerp(grid[i+1],x)
		var hi := grid[i+5].lerp(grid[i+6],x)
		return p+lo.lerp(hi,z)
	if absf(p.x)>=WIDTH.x:
		if absf(p.z)>=WIDTH.y: return p
		return p+(dz*p)*(1.-smoothstep(0.,WIDTH.y,absf(p.z)))
	var x := 1.-smoothstep(0.,WIDTH.x,absf(p.x))
	if absf(p.z)>=WIDTH.y: return p+(dx*p)*x
	var z := 1.-smoothstep(0.,WIDTH.y,absf(p.z))
	return p+(dx*p)*(x*(1.-z))+(dz*p)*(z*(1.-x))+(corner*p)*(x*z)

# Evaluate the centre and Jacobian of a collider in one pass. An outer
# bay is outside both blends, even when another bay on this deck bends.
func proxy(p: Vector3,axes: Basis,center: Vector3) -> Transform3D:
	if grid:
		var sample := _grid_sample(p)
		var x := sample.basis.x.normalized()
		var y := sample.basis.z.cross(x).normalized()
		return Transform3D(Basis(x,y,x.cross(y))*axes,sample.origin-center)
	var outer_x := absf(p.x)>=WIDTH.x
	var outer_z := absf(p.z)>=WIDTH.y
	if outer_x and outer_z: return Transform3D(axes,p-center)
	# Beyond one strip, both its blend and its derivative are exactly
	# zero. The remaining derivative still rotates the proxy at the lip.
	if outer_x or outer_z:
		var m := dx if outer_z else dz
		if m==ZERO: return Transform3D(axes,p-center)
		var t := absf(p.x)/WIDTH.x if outer_z else absf(p.z)/WIDTH.y
		var weight := 1.-t*t*(3.-2.*t)
		var offset := m*p
		var j := Basis(Vector3.RIGHT+m.basis.x*weight,Vector3.UP+m.basis.y*weight,Vector3.BACK+m.basis.z*weight)
		if outer_z: j.x += offset*(-6.*t*(1.-t)*signf(p.x)/WIDTH.x)
		else: j.z += offset*(-6.*t*(1.-t)*signf(p.z)/WIDTH.y)
		if j.determinant()<.001: j = Basis.IDENTITY
		return Transform3D(j.orthonormalized()*axes,p+offset*weight-center)
	var sample := _sample(p)
	return Transform3D(sample.basis.orthonormalized()*axes,sample.origin-center)

func tangent(p: Vector3) -> Basis:
	return _grid_sample(p).basis if grid else _sample(p).basis

func _sample(p: Vector3) -> Transform3D:
	var tx := clampf(absf(p.x)/WIDTH.x,0.,1.)
	var tz := clampf(absf(p.z)/WIDTH.y,0.,1.)
	var x := 1.-tx*tx*(3.-2.*tx)
	var z := 1.-tz*tz*(3.-2.*tz)
	var wx := x*(1.-z)
	var wz := z*(1.-x)
	var wc := x*z
	var a := dx*p
	var b := dz*p
	var c := corner*p
	var jac := Basis(Vector3.RIGHT+dx.basis.x*wx+dz.basis.x*wz+corner.basis.x*wc,
		Vector3.UP+dx.basis.y*wx+dz.basis.y*wz+corner.basis.y*wc,
		Vector3.BACK+dx.basis.z*wx+dz.basis.z*wz+corner.basis.z*wc)
	jac.x += (a*(1.-z)+(c-b)*z)*(-6.*tx*(1.-tx)*signf(p.x)/WIDTH.x)
	jac.z += (b*(1.-x)+(c-a)*x)*(-6.*tz*(1.-tz)*signf(p.z)/WIDTH.y)
	if jac.determinant()<.001: jac = Basis.IDENTITY
	return Transform3D(jac,p+a*wx+b*wz+c*wc)

func unproject(local: Vector3) -> Vector3:
	var p := local
	for iteration in 6:
		var error := local-project(p)
		if error.length_squared()<1.e-10: break
		p += error if iteration<2 else tangent(p).inverse()*error
	return p

# One shared texture for intact batches and voxel patches. Three float
# rows store each affine displacement. No per-part CPU mesh rewrites.
static func _pack(image: Image,col: int,row: int,m: Transform3D) -> void:
	var b := m.basis
	image.set_pixel(col,row,Color(b.x.x,b.y.x,b.z.x,m.origin.x))
	image.set_pixel(col+1,row,Color(b.x.y,b.y.y,b.z.y,m.origin.y))
	image.set_pixel(col+2,row,Color(b.x.z,b.y.z,b.z.z,m.origin.z))

func publish(image: Image,row: int) -> void:
	var o := pose.origin
	image.set_pixel(0,row,Color(o.x,o.y,o.z,1. if active else 0.))
	if active:
		_pack(image,1,row,dx)
		_pack(image,4,row,dz)
		_pack(image,7,row,corner)
