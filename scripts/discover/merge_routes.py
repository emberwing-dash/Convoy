# merge_routes.py — add a newly built route batch to the app's discover_routes.json.
# Keeps every existing route; adds new ids only; adds the 'permit' tag where a Protected Area / Inner Line permit applies.
import json, sys
app_path, new_path = sys.argv[1], sys.argv[2]
app = json.load(open(app_path)); new = json.load(open(new_path))
PERMIT = {"rt-leh-nubra", "rt-leh-pangong", "rt-leh-tsomoriri", "rt-leh-hanle", "rt-gangtok-tsomgo", "rt-gangtok-lachen", "rt-guwahati-tawang"}
have = {r["id"] for r in app["routes"]}
for r in app["routes"]:
    if r["id"] in PERMIT and "permit" not in r["tags"]: r["tags"].append("permit")
added = [r for r in new["routes"] if r["id"] not in have]
app["routes"] += added
app["count"] = len(app["routes"])
app["attribution"] = "Road lines and town positions: Apple Maps (some legs: OSRM on OpenStreetMap roads, © OpenStreetMap contributors, ODbL). Route selection: Convoy."
json.dump(app, open(app_path, "w"), ensure_ascii=False, sort_keys=True, separators=(",", ":"))
print(f"added {len(added)}; total {app['count']}")
