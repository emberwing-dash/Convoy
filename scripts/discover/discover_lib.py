#!/usr/bin/env python3
# Convoy Discover — shared constants.
# NOTE (2026-12-15): the Overpass helpers below are LEGACY and unused — bulk data now comes from the
# Geofabrik extract (extract_pbf.py). Only TEST_CITIES and STATES are still imported (nearby_services.py).
# Two tiers:
#   DEST_SELECTORS  -> curated long-distance destinations  -> BUNDLED catalogue (discover_places.json)
#   SVC_SELECTORS   -> everyday nearby services            -> DYNAMIC, fetched around a location (never bundled)
# Place/road data (c) OpenStreetMap contributors (ODbL). Photos: Wikimedia Commons (per-photo licence).
import json, re, sys, time, urllib.request, urllib.parse

OVERPASS = ["https://overpass-api.de/api/interpreter",
            "https://overpass.kumi.systems/api/interpreter",
            "https://z.overpass-api.de/api/interpreter"]
COMMONS  = "https://commons.wikimedia.org/w/api.php"
WIKIDATA = "https://www.wikidata.org/wiki/Special:EntityData/{}.json"
UA = "ConvoyDiscoverBot/1.0 (motorcycle app)"
ATTRIB = "Place & road data (c) OpenStreetMap contributors (ODbL)"

# --- Tier B: curated destinations (discoverable from anywhere) ---
DEST_SELECTORS = {
 "viewpoint":   ['node["tourism"="viewpoint"]["name"]','node["natural"="peak"]["name"]["wikidata"]','node["natural"="saddle"]["name"]'],
 "waterfall":   ['node["waterway"="waterfall"]["name"]','way["waterway"="waterfall"]["name"]'],
 "mountainPass":['node["mountain_pass"="yes"]["name"]'],
 "lake":        ['way["natural"="water"]["name"]["water"~"lake|reservoir"]'],
 "beach":       ['node["natural"="beach"]["name"]','way["natural"="beach"]["name"]'],
 "forest":      ['way["boundary"="national_park"]["name"]','way["leisure"="nature_reserve"]["name"]'],
 "hillStation": ['node["place"~"town|village"]["ele"]["name"]'],
 "historical":  ['node["historic"]["name"]["wikidata"]','way["historic"]["name"]["wikidata"]','node["historic"~"fort|castle|monument"]["name"]'],
 "attraction":  ['node["tourism"="attraction"]["name"]["wikidata"]','node["tourism"="museum"]["name"]','node["amenity"="place_of_worship"]["name"]["wikidata"]'],
}
# --- Tier A: everyday services (fetched dynamically around a rider / destination) ---
SVC_SELECTORS = {
 "fuel":      ['node["amenity"="fuel"]'],
 "charging":  ['node["amenity"="charging_station"]'],
 "cafe":      ['node["amenity"="cafe"]["name"]'],
 "restaurant":['node["amenity"="restaurant"]["name"]'],
 "dhaba":     ['node["amenity"="restaurant"]["name"~"Dhaba",i]'],
 "service":   ['node["shop"="car_repair"]["name"]','node["shop"="tyres"]["name"]','node["amenity"="car_wash"]["name"]'],
 "motoShop":  ['node["shop"="motorcycle"]["name"]'],
 "hospital":  ['node["amenity"="hospital"]["name"]','node["amenity"="clinic"]["name"]'],
 "pharmacy":  ['node["amenity"="pharmacy"]["name"]'],
 "police":    ['node["amenity"="police"]["name"]'],
 "atm":       ['node["amenity"="atm"]["name"]'],
 "parking":   ['node["amenity"="parking"]["name"]["access"!~"private"]'],
 "toilet":    ['node["amenity"="toilets"]["name"]'],
 "hotel":     ['node["tourism"~"hotel|guest_house|hostel|motel"]["name"]','node["tourism"="camp_site"]["name"]'],
}

STATES = {
 "Andhra Pradesh":(12.6,76.7,19.9,84.8),"Arunachal Pradesh":(26.6,91.5,29.5,97.4),"Assam":(24.1,89.7,28.2,96.0),
 "Bihar":(24.3,83.3,27.5,88.3),"Chhattisgarh":(17.8,80.2,24.1,84.4),"Goa":(14.9,73.6,15.8,74.4),
 "Gujarat":(20.1,68.1,24.7,74.5),"Haryana":(27.6,74.4,30.9,77.6),"Himachal Pradesh":(30.3,75.5,33.3,79.1),
 "Jharkhand":(21.9,83.3,25.4,87.9),"Karnataka":(11.5,74.0,18.5,78.6),"Kerala":(8.2,74.8,12.8,77.4),
 "Madhya Pradesh":(21.0,74.0,26.9,82.8),"Maharashtra":(15.6,72.6,22.1,80.9),"Manipur":(23.8,92.9,25.7,94.8),
 "Meghalaya":(25.0,89.8,26.1,92.8),"Mizoram":(21.9,92.2,24.5,93.4),"Nagaland":(25.2,93.3,27.0,95.3),
 "Odisha":(17.8,81.3,22.6,87.5),"Punjab":(29.5,73.9,32.5,76.9),"Rajasthan":(23.0,69.5,30.2,78.3),
 "Sikkim":(27.0,88.0,28.2,88.9),"Tamil Nadu":(8.0,76.2,13.6,80.4),"Telangana":(15.8,77.2,19.9,81.4),
 "Tripura":(22.9,91.1,24.6,92.4),"Uttar Pradesh":(23.8,77.0,30.5,84.7),"Uttarakhand":(28.7,77.5,31.5,81.1),
 "West Bengal":(21.5,85.8,27.3,89.9),"Ladakh":(32.2,75.8,36.0,80.3),"Jammu and Kashmir":(32.2,73.8,35.0,79.5),
 "Delhi":(28.4,76.8,28.9,77.4),"Puducherry":(11.7,79.6,12.1,79.9),"Chandigarh":(30.6,76.7,30.8,76.9),
 "Andaman and Nicobar":(6.7,92.2,13.7,94.3),"Lakshadweep":(8.0,71.6,12.3,74.0),"Dadra & Daman & Diu":(20.0,72.8,20.8,73.2),
}
# Test locations for nearby-service geographic validation (urban + hill + rural).
TEST_CITIES = {
 "Chennai":(13.0827,80.2707),"Bengaluru":(12.9716,77.5946),"Coorg (Madikeri)":(12.4208,75.7397),
 "Mumbai":(19.0760,72.8777),"Pune":(18.5204,73.8567),"Delhi":(28.6139,77.2090),"Manali":(32.2432,77.1892),
 "Shimla":(31.1048,77.1734),"Guwahati":(26.1445,91.7362),"Shillong":(25.5788,91.8933),"Jaipur":(26.9124,75.7873),
 "Kochi":(9.9312,76.2673),"Leh":(34.1526,77.5771),"Spiti (Kaza)":(32.2270,78.0718),"Chikmagalur":(13.3161,75.7720),
}

def http(url, data=None, tries=3, timeout=180):
    last=None
    for _ in range(tries):
        try:
            req=urllib.request.Request(url, data=data, headers={"User-Agent":UA,"Content-Type":"application/x-www-form-urlencoded"})
            with urllib.request.urlopen(req, timeout=timeout) as r: return r.read()
        except Exception as e: last=e; time.sleep(4)
    raise last

def overpass(query):
    body=f"[out:json][timeout:180];({query});out center tags;".encode()
    for ep in OVERPASS:
        try: return json.loads(http(ep, data=b"data="+urllib.parse.quote(body).encode()))
        except Exception as e: print(f"    overpass {ep} failed: {e}", file=sys.stderr); time.sleep(3)
    return {"elements":[]}

_pc={}
def commons_photo(fn):
    if not fn: return None
    if fn in _pc: return _pc[fn]
    title=fn if fn.startswith("File:") else "File:"+fn
    q={"action":"query","format":"json","titles":title,"prop":"imageinfo","iiprop":"url|extmetadata","iiurlwidth":"1280"}
    try:
        d=json.loads(http(COMMONS+"?"+urllib.parse.urlencode(q),timeout=40)); ii=next(iter(d["query"]["pages"].values()))["imageinfo"][0]; ex=ii.get("extmetadata",{})
        res={"url":ii.get("thumburl") or ii.get("url"),"credit":re.sub("<[^>]+>","",ex.get("Artist",{}).get("value","")) or "Wikimedia Commons",
             "license":ex.get("LicenseShortName",{}).get("value"),"license_url":ex.get("LicenseUrl",{}).get("value"),"description_url":ii.get("descriptionurl")}
    except Exception: res=None
    _pc[fn]=res; time.sleep(0.3); return res

_wc={}
def wikidata_image(qid):
    if not qid or not re.match(r"Q\d+$",qid): return None
    if qid in _wc: return _wc[qid]
    try: d=json.loads(http(WIKIDATA.format(qid),timeout=40)); res=commons_photo(d["entities"][qid]["claims"]["P18"][0]["mainsnak"]["datavalue"]["value"])
    except Exception: res=None
    _wc[qid]=res; time.sleep(0.2); return res

def photo_for(t, want):
    if not want: return []
    p=None
    if t.get("wikimedia_commons","").startswith("File:"): p=commons_photo(t["wikimedia_commons"])
    if not p and t.get("wikidata"): p=wikidata_image(t["wikidata"])
    return [{k:v for k,v in p.items() if v}] if p else []

def coord_of(el):
    if el.get("type")=="node": return el.get("lat"),el.get("lon")
    c=el.get("center") or {}; return c.get("lat"),c.get("lon")

def valid(lat,lon):
    return lat is not None and lon is not None and -90<=lat<=90 and 68<=lon<=98 and not (lat==0 and lon==0)

def slugify(cat,name,lat,lon):
    return f"in-{cat}-"+re.sub(r'[^a-z0-9]+','-',(name or '').lower()).strip('-')[:40]+f"-{round(lat,3)}-{round(lon,3)}"

def facts_from(t):
    addr=", ".join(x for x in [t.get("addr:street"),t.get("addr:city") or t.get("addr:town"),t.get("addr:district"),t.get("addr:postcode")] if x)
    out=[]
    for k,lbl in [("addr","Address"),("opening_hours","Hours"),("phone","Phone"),("website","Website"),
                  ("brand","Brand"),("operator","Operator"),("ele","Elevation (m)"),("stars","Stars"),
                  ("cuisine","Cuisine"),("internet_access","Wi-Fi"),("capacity","Capacity"),("fuel:diesel","Diesel"),("socket:type2","EV Type-2")]:
        v=addr if k=="addr" else t.get(k)
        if v: out.append({"label":lbl,"value":str(v)})
    return out

def to_place(el, cat, region, want_photos):
    t=el.get("tags",{}); name=t.get("name") or t.get("name:en")
    if not name: return None
    lat,lon=coord_of(el)
    if not valid(lat,lon): return None
    return {"id":slugify(cat,name,lat,lon),"name":name,"region":region,"category":cat,
            "coord":{"lat":lat,"lon":lon},"summary":t.get("description","") or "",
            "photos":photo_for(t,want_photos),"facts":facts_from(t),
            "tags":[v for v in [t.get("tourism"),t.get("historic"),t.get("natural"),t.get("cuisine")] if v],
            "fame":None,"popularity":None,"isClosed":False,"source":"osm",
            "source_url":f"https://www.openstreetmap.org/{el.get('type')}/{el.get('id')}","source_license":"ODbL"}
