"""Regenerates lib/engine/default_categories.dart from the Python engine's category map.
Run from the project root:  python app/tool/gen_categories.py"""
import json, pathlib
root = pathlib.Path(__file__).resolve().parents[2]
m = json.load(open(root / "backend/sfo/categories.json", encoding="utf-8"))
lines = ["// GENERATED from backend/sfo/categories.json by tool/gen_categories.py. Do not edit by hand.",
         "const Map<String, String> defaultCategoryMap = {"]
lines += [f"  '{k}': '{v}'," for k, v in m.items()]
lines.append("};\n")
(root / "app/lib/engine/default_categories.dart").write_text("\n".join(lines), encoding="utf-8")
print("written", len(m), "entries")
