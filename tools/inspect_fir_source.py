"""Read Poly Haven's original Blend without evaluating or exporting high-poly meshes."""
import bpy, json, pathlib
ROOT = pathlib.Path(__file__).resolve().parents[1]
report = {"objects": [], "node_groups": []}
for ob in bpy.data.objects:
    item = {"name": ob.name, "type": ob.type, "hide_render": ob.hide_render,
            "location": list(ob.location), "scale": list(ob.scale),
            "collections": [c.name for c in ob.users_collection],
            "modifiers": []}
    if ob.type == "MESH":
        item.update(vertices=len(ob.data.vertices), polygons=len(ob.data.polygons),
                    materials=[m.name if m else "" for m in ob.data.materials],
                    attributes=[(a.name,a.domain,a.data_type) for a in ob.data.attributes])
    if ob.type == "CURVE": item["splines"] = len(ob.data.splines)
    for mod in ob.modifiers:
        entry = {"name": mod.name, "type": mod.type, "viewport": mod.show_viewport, "render": mod.show_render}
        if mod.type == "NODES":
            entry["group"] = mod.node_group.name
            entry["values"] = {str(k): str(v) for k,v in mod.items()}
        item["modifiers"].append(entry)
    report["objects"].append(item)
for ng in bpy.data.node_groups:
    if ng.bl_idname != "GeometryNodeTree": continue
    report["node_groups"].append({"name":ng.name,
        "inputs":[{"name":s.name,"identifier":s.identifier,"default":str(getattr(s,"default_value",""))} for s in ng.interface.items_tree],
        "nodes":[{"name":n.name,"type":n.bl_idname,"inputs":{i.name:str(i.default_value) for i in n.inputs if hasattr(i,"default_value") and not i.is_linked}} for n in ng.nodes]})
target = ROOT / "evidence/fir-source-cache-0.1.18/source-inspection.json"
target.write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding="utf-8")
print("FIR_SOURCE_INSPECTION", str(target), "objects",len(report["objects"]),"groups",len(report["node_groups"]))
