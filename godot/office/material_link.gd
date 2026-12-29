extends RefCounted
## Reduced game laws in the tower's own length, mass and time units.
## History belongs to the connected members, not to a transient Jolt RID.
## No parameter here is an engineering property of a real building.

class Compression:
	var capacity := 0.
	var travel := .42
	var permanent := 0.
	var spent := 0.
	var broken := false
	var shortening := 0.

	# Unilateral contact. Only new plastic travel consumes the member.
	# Reopening a gap cannot pull the upper group back down.
	func reaction(approach: float) -> float:
		if broken: return 0.
		var elastic := travel*.12
		var advance := clampf(approach-elastic,permanent,travel)
		if advance>permanent:
			var average := (permanent+advance)*.5/travel
			spent += capacity*(advance-permanent)*(1.-.88*average)
			permanent = advance
		shortening = clampf(approach,permanent,travel+elastic)
		if permanent>=travel:
			broken = true
			return 0.
		return capacity*(1.-.88*permanent/travel)*clampf((approach-permanent)/elastic,0.,1.)

# A crack sheds the stiff facing. The remaining strand can stretch,
# acquire slack on unloading, and eventually pull out. Axial tension and
# transverse slip share a finite extension budget. Compression is handled
# by contact, not by a strand that can push through a closed interface.
class Strand:
	var cracked := false
	var broken := false
	var slack := 0.
	var spent := 0.
	func tension(length: float,strength: float) -> float:
		if broken or length<=slack: return 0.
		if strength<=0.:
			broken = true
			return 0.
		if length>.044*strength: cracked = true
		var elastic := .076*strength
		var limit := .17+.49*strength
		var advance := clampf(length-elastic,slack,limit)
		if advance>slack:
			spent += (advance-slack)*2.15*strength
			slack = advance
		if slack>=limit:
			broken = true
			return 0.
		var steel := 2.15*strength*clampf((length-slack)/elastic,0.,1.)
		return steel if cracked else steel+length*28.

# Return mapping for an elastic / plastic rotational spring. Store the
# plastic rotation in the lower member's frame, independent of world yaw.
class Hinge:
	var rest := Vector3.ZERO
	var travel := 0.
	var spent := 0.
	var broken := false
	func moment(angle: Vector3,rigidity: float,area: float) -> Vector3:
		if broken: return Vector3.ZERO
		var elastic := angle-rest
		var limit := .036+.029*area
		if elastic.length()>limit:
			var excess := elastic-elastic.limit_length(limit)
			rest += excess
			travel += excess.length()
			spent += rigidity*limit*excess.length()
			elastic -= excess
		if travel>.11+.26*area:
			broken = true
			return Vector3.ZERO
		return -elastic*rigidity
