extends RefCounted
## Static layered ridgelines beyond the playable terrain. No physics or lights.
static func build() -> ArrayMesh:
	var st:=SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var center:=Vector3(0,0,-900)
	for layer in 3:
		for i in 192:
			for band in 8:
				for corner in [Vector2i(0,0),Vector2i(0,1),Vector2i(1,0),Vector2i(1,0),Vector2i(0,1),Vector2i(1,1)]:
					var angle:=float(i+corner.x)/192.0*TAU
					var t:=float(band+corner.y)/8.0
					var phase:=float(layer)*1.37
					var crest:=185.0+float(layer)*81.0+sin(angle*3.0+phase)*43.0+sin(angle*7.0-phase)*26.0+sin(angle*13.0+phase)*11.0+sin(angle*29.0-phase)*3.0
					var radius:=1560.0+float(layer)*420.0+t*380.0+sin(angle*5.0+phase)*38.0*t
					var y:=lerpf(-12.0,crest,smoothstep(0.0,1.0,t))
					st.set_color(Color(float(layer)/2.0,t,0.5+sin(angle*5.0+phase)*0.5,1.0))
					st.add_vertex(center+Vector3(cos(angle)*radius,y,sin(angle)*radius))
	st.generate_normals()
	st.index()
	return st.commit()
