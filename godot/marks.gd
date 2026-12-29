extends Control

var sites: Array[Dictionary] = []
var camera: Camera3D
var hover := {}
var power: float
var base_font: SystemFont

func _ready() -> void:
	base_font = SystemFont.new()
	base_font.font_names = PackedStringArray(["Microsoft YaHei UI","Noto Sans CJK SC","PingFang SC"])
	base_font.font_weight = 650

func _draw() -> void:
	if not camera: return
	var accent := Color("#ffc354")
	var dark := Color("#12202c")
	if not hover.is_empty():
		var at: Vector3 = hover.at
		if not camera.is_position_behind(at):
			var c := camera.unproject_position(at)
			var r := camera.unproject_position(at+power*camera.global_basis.x).distance_to(c)
			draw_circle(c,r,Color(1,.61,.13,.067))
			draw_arc(c,r,0,TAU,96,Color(1,.74,.28,.76),1.5,true)
			draw_circle(c,4.,dark)
			draw_circle(c,2.5,accent)
			var text := "散落构件"
			if not hover.get("pile",false):
				var p: Object = hover.part
				var label: String = ["承重柱","楼板","幕墙" if p.kind==2 else "外饰面"][p.role]
				text = "%02d F   %s    %d%%"%[(p.cell>>4)+1,label,roundi(p.section*100)]
			draw_rect(Rect2(c+Vector2(20,-23),Vector2(160,31)),Color(.022,.039,.06,.84))
			draw_string(base_font,c+Vector2(29,-2),text,HORIZONTAL_ALIGNMENT_LEFT,-1,15,Color.WHITE)
	for i in sites.size():
		var at: Vector3 = sites[i].at
		if camera.is_position_behind(at): continue
		var c := camera.unproject_position(at)
		draw_circle(c,17.,dark)
		draw_circle(c,14.,accent)
		draw_string(base_font,c+Vector2(-13,5.5),str(i+1),HORIZONTAL_ALIGNMENT_CENTER,26,16,dark)
