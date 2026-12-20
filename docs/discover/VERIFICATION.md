# Discover data — verification

Bundle `data/osm/staging-261213/promote-photos/discover_places.json` (6.7 MB), services `data/osm/staging-261213/services.csv`. Every number below is counted from these files when this script ran.

## 1. The original 490 curated destinations

| Check | Result |
|---|---|
| Embedded records | 490 |
| Unique ids | 490 |
| Embedded JSON identical to git HEAD (76facad) | yes |
| Bundled records reusing an embedded id | 0 |

## 2. Curated destinations added (by category)

| Category | New places |
|---|---|
| attraction | 3330 |
| historical | 1791 |
| mountainPass | 1560 |
| temple | 1291 |
| fort | 1031 |
| viewpoint | 1000 |
| nationalPark | 683 |
| lake | 667 |
| beach | 584 |
| peak | 438 |
| waterfall | 436 |
| hillRoad | 75 |
| hillStation | 36 |
| valley | 30 |
| **Total** | 12952 |

## 3. Destinations by state / union territory (new + embedded)

| State/UT | New | Curated 490 | Total | Districts with ≥1 new place / districts mapped |
|---|---|---|---|---|
| Kerala | 1518 | 70 | 1588 | 14/15 |
| Maharashtra | 1389 | 52 | 1441 | 34/36 |
| Tamil Nadu | 1160 | 37 | 1197 | 38/38 |
| Karnataka | 965 | 28 | 993 | 31/31 |
| Jammu and Kashmir | 681 | 17 | 698 | 20/20 |
| Andhra Pradesh | 590 | 22 | 612 | 28/28 |
| Himachal Pradesh | 577 | 24 | 601 | 12/12 |
| Uttarakhand | 572 | 11 | 583 | 13/13 |
| Gujarat | 549 | 11 | 560 | 34/34 |
| Rajasthan | 519 | 21 | 540 | 36/40 |
| Ladakh | 515 | 20 | 535 | 7/7 |
| Uttar Pradesh | 472 | 9 | 481 | 57/75 |
| Madhya Pradesh | 387 | 29 | 416 | 46/55 |
| West Bengal | 383 | 12 | 395 | 23/23 |
| Delhi | 328 | 4 | 332 | 12/13 |
| Goa | 313 | 4 | 317 | 3/3 |
| Telangana | 282 | 6 | 288 | 32/33 |
| Punjab | 217 | 2 | 219 | 22/23 |
| Odisha | 198 | 17 | 215 | 27/30 |
| Andaman and Nicobar Islands | 180 | 9 | 189 | 3/3 |
| Sikkim | 184 | 2 | 186 | 6/6 |
| Arunachal Pradesh | 130 | 9 | 139 | 19/21 |
| Bihar | 124 | 5 | 129 | 29/38 |
| Meghalaya | 118 | 7 | 125 | 7/12 |
| Assam | 94 | 23 | 117 | 24/35 |
| Haryana | 94 | 1 | 95 | 18/22 |
| Jharkhand | 72 | 12 | 84 | 18/24 |
| Chhattisgarh | 79 | 5 | 84 | 24/31 |
| Puducherry | 69 | 1 | 70 | 1/2 |
| Nagaland | 58 | 1 | 59 | 10/17 |
| Manipur | 47 | 4 | 51 | 12/16 |
| Chandigarh | 31 | 3 | 34 | 0/1 |
| Tripura | 21 | 2 | 23 | 8/8 |
| Mizoram | 17 | 4 | 21 | 10/11 |
| Dadra and Nagar Haveli and Daman and Diu | 16 | 3 | 19 | 3/3 |
| Lakshadweep | 3 | 3 | 6 | 0/1 |

States/UTs with no destination at all: none. District polygons in the extract: 786; districts with ≥1 new place: 681; districts with no destination at all (new or curated): 89.

Districts with no destination, by state:

- **Uttar Pradesh** (17): Amethi, Auraiya, Azamgarh, Badaun, Baghpat, Bahraich, Barabanki, Fatehpur, Hapur, Jalaun, Kanpur Dehat, Kasganj, Muzaffarnagar, Sambhal, Security Men Path Way, Shamli, Sultanpur
- **Assam** (10): Bajali, Barpeta, Biswanath, Darrang, Hailakandi district, Marigaon, Nalbari, South Salmara-Mankachar, Tamulpur, West Karbi Anglong
- **Madhya Pradesh** (8): Agar Malwa, Alirajpur, Betul, Guna, Harda, Jhabua, Narsinghpur, Shahdol
- **Bihar** (8): Arwal, Buxar, Gopalganj, Khagaria, Madhepura, Purnia, Sheikhpura, Sheohar
- **Chhattisgarh** (7): Bemetara, Dantewada, Jashpur, Kondagaon, Mohla-Manpur-Ambagarh Chowki, Raigarh, Uttar Bastar Kanker
- **Nagaland** (6): Longleng, Niuland, Shamator, Tuensang, Wokha, Zünheboto
- **Jharkhand** (4): Garhwa, Godda, Lohardaga, Pakur
- **Manipur** (4): Chandel district, Jiribam district, Kakching district, Kamjong district
- **Meghalaya** (4): East Garo Hills, Eastern West Khasi Hills, North Garo Hills, West Garo Hills
- **Rajasthan** (4): Balotra, Barmer, Didwana-Kuchaman, Kotputli-Behror
- **Haryana** (4): Charkhi Dadri, Jind, Kaithal, Palwal
- **Arunachal Pradesh** (3): Lepa Rada, Siang district, Tirap
- **Odisha** (3): Bhadrak, Boudh, Subarnapur
- **Maharashtra** (2): Hingoli, Parbhani District
- **Telangana** (1): Jayashankar Bhupalapally
- **Punjab** (1): Shaheed Bhagat Singh Nagar
- **Mizoram** (1): Khawzawl
- **Kerala** (1): Alamkode Grama Panchayath, Malappuram District
- **Delhi** (1): Outer North Delhi

## 4. Duplicates and coordinates — destinations

| Check | Count |
|---|---|
| Duplicate ids (merged catalogue) | 0 |
| Same Wikidata item twice | 0 |
| Same name within 1 km | 26 |
| Coordinates outside India's bounding box | 0 |

Examples: Sunset Point (osm-n918557408 / osm-w322831433); Shahi Sunehri Masjid (osm-n1038357043 / osm-w265824671); Chobia Pass (osm-n8848309917 / osm-n7674266226); Kugti Pass (osm-n8214118119 / osm-n6918145897); Sersank La (osm-n8210131817 / osm-n7674714115); Jain temple (osm-n1673175507 / osm-n1668645383); Back waters boating (osm-n11066997206 / osm-n11066894205); Fishing spot (osm-n13028535602 / osm-n11074532610)

Duplicates removed while building: **393** OSM-vs-OSM merges (same full name: 373, same core name + category group: 20), **266** matched to the curated 490 (wikidata: 186, same full name: 60, same core name + category group: 20). Merges across different categories: 23. Merge distance: median 0.114 km, max 14.66 km.

Ambiguous merges needing review: **70** of 393 (>1 km apart: 30, cross-category: 23, core-name-only: 20, names differ: 20). Full list: `MERGES_REVIEW.csv`.

| Kept | Dropped | Categories | km | Flags |
|---|---|---|---|---|
| Nagarjuna Sagar-Srisailam WLS | Nagarjuna Sagar-Srisailam WLS | nationalPark / nationalPark | 14.66 | >1 km apart |
| Peechi-Vazhani Wildlife Sanctuary | Peechi-Vazhani Wildlife Sanctuary | nationalPark / nationalPark | 9.485 | >1 km apart |
| Ashtamudi Lake | Ashtamudi Lake | lake / lake | 7.849 | >1 km apart |
| Sikhwna Jwhwlao National Park | Sikhwna Jwhwlao National Park | nationalPark / nationalPark | 6.916 | >1 km apart |
| Gautam Buddha WLS | Gautam Buddha WLS | nationalPark / nationalPark | 6.578 | >1 km apart |
| Shendurney Wildlife Sanctuary | Shendurney Wildlife Sanctuary | nationalPark / nationalPark | 6.093 | >1 km apart |
| Neyyar Wildlife Sanctuary | Neyyar Wildlife Sanctuary | nationalPark / nationalPark | 4.954 | >1 km apart |
| Khuntaghat | Khuntaghat | lake / lake | 3.873 | >1 km apart |
| Karnala Bird Sanctuary | Karnala Bird Sanctuary | nationalPark / nationalPark | 1.783 | >1 km apart |
| Varca Beach | Varca Beach | beach / beach | 1.642 | >1 km apart |
| Rajwada | Rajwada | fort / fort | 1.527 | >1 km apart |
| Peppara Wildlife Sanctuary | Peppara Wildlife Sanctuary | nationalPark / nationalPark | 1.482 | >1 km apart |
| Ambardi Safari Park | Ambardi Safari Park | attraction / attraction | 1.436 | >1 km apart |
| Kashmiri Gate | Kashmiri Gate | historical / historical | 1.345 | >1 km apart |
| Idukki Wildlife Sanctuary | Idukki Wildlife Sanctuary | nationalPark / nationalPark | 1.343 | >1 km apart |
| Tarkarli beach | Tarkarli beach | beach / beach | 1.305 | >1 km apart |
| Root bridge | Root bridge | attraction / attraction | 1.303 | >1 km apart |
| Chenkottakkolli River Side View Point | Chenkottakkolli River Side View Point | viewpoint / viewpoint | 1.279 | >1 km apart |
| Beach Near Vijaydurg | Beach Near Vijaydurg | beach / beach | 1.24 | >1 km apart |
| Umlung La | Umlung La | mountainPass / mountainPass | 1.209 | >1 km apart |
| Aarti | Aarti | attraction / attraction | 1.192 | >1 km apart |
| Colva Beach | Colva Beach | beach / beach | 1.179 | >1 km apart |
| Athirappalli Waterfalls | Athirappalli | viewpoint / viewpoint | 1.139 | core-name-only, >1 km apart, names differ |
| Creek | Creek | waterfall / waterfall | 1.104 | >1 km apart |
| Belambar beach | Belambar beach | beach / beach | 1.1 | >1 km apart |
| Sacred Heart Church | Sacred Heart Church | temple / temple | 1.08 | >1 km apart |
| Dzukou Valley Viewpoint | Dzukou Valley Viewpoint | viewpoint / viewpoint | 1.068 | >1 km apart |
| Enna Ooru Tribal Heritage Village | Enna Ooru Tribal Heritage Village | attraction / attraction | 1.068 | >1 km apart |
| Idukki Reservoir | Idukki reservoir | lake / lake | 1.01 | >1 km apart |
| Kolli Hills Ghat Road | Kolli Hills Ghat Road | hillRoad / hillRoad | 1.001 | >1 km apart |
| Periyar Wildlife Sanctuary (Entrance) | Periyar Wildlife Sanctuary (Entrance) | nationalPark / attraction | 0.682 | cross-category |
| Anchuruli | Anchuruli Waterfalls | waterfall / waterfall | 0.486 | core-name-only, names differ |
| Mount Manipur | Mount Manipur | peak / attraction | 0.477 | cross-category |
| Ganpatipule | Ganpatipule Beach | beach / beach | 0.474 | core-name-only, names differ |
| Belapur Waterfalls | Belapur Waterfall | waterfall / waterfall | 0.43 | core-name-only, names differ |
| jaisalmer | Jaisalmer Fort | fort / fort | 0.427 | core-name-only, names differ |
| Fort Bahadurgarh | Bahadurgarh Fort | fort / fort | 0.413 | core-name-only, names differ |
| Dhobi Waterfall | Dhobi | waterfall / waterfall | 0.366 | core-name-only, names differ |
| Prabalgad | Prabalgad Fort | fort / historical | 0.299 | cross-category, core-name-only, names differ |
| Kumbhalgarh | Kumbhalgarh Fort | fort / fort | 0.295 | core-name-only, names differ |

Random sample of all merges (kept ← dropped):

| Kept | Dropped | Categories | km | Rule |
|---|---|---|---|---|
| Jaisalmer War Museum | Jaisalmer War Museum | attraction / attraction | 0.005 | same full name |
| Devigol | Devigol | attraction / attraction | 0.185 | same full name |
| Ponmudi Hanging Bridge | Ponmudi Hanging Bridge | viewpoint / attraction | 0.035 | same full name |
| Taragarh Fort | Taragarh Fort | fort / fort | 0.254 | same full name |
| Bahu Fort | Bahu Fort | fort / fort | 0.009 | same full name |
| Worli Fort | Worli Fort | fort / fort | 0.001 | same full name |
| Hargad Fort | Hargad Fort | fort / fort | 0.517 | same full name |
| Deur Kothar | Deur Kothar | historical / historical | 0.114 | same full name |
| Daiñthlen Falls | Dainthlen falls | waterfall / waterfall | 0.122 | same full name |
| Sunset viewpoint | Sunset Viewpoint | viewpoint / viewpoint | 0.025 | same full name |
| Siridao Beach | Siridao Beach | beach / beach | 0.797 | same full name |
| First Ghat Road ( Tirumala - Tirupati Down Road ) | First Ghat Road ( Tirumala - Tirupati Down Road ) | hillRoad / hillRoad | 0.114 | same full name |
| Barabati Fort | Barabati Fort | historical / fort | 0.12 | same full name |
| Kumbhalgarh | Kumbhalgarh Fort | fort / fort | 0.295 | same core name + category group |
| Pdem Falls | Pdem Falls | waterfall / waterfall | 0.158 | same full name |

## 5. State and district assignment

State/UT outlines available: 36 of 36.
- Arunachal Pradesh: union of 21/25 district outlines (own outline failed to assemble)

| Assignment | State | District |
|---|---|---|
| Point inside the polygon | 12753 | 12755 |
| Nearest polygon (coast/border, ≤ 10 km / ≤ 5 km) | 162 | 158 |
| Wikidata item placed by polygon | 37 | — |
| No district polygon | — | 39 |

OSM features that matched one of the curated 490: **266**. Same state as the curated record: **236** (88%).

Disagreements (OSM point state vs curated record):
- Hogenakkal Falls: OSM → Karnataka, curated → Tamil Nadu (same full name)
- Shingo La Pass: OSM → Himachal Pradesh, curated → Ladakh (wikidata)
- Fotu La: OSM → Ladakh, curated → Jammu and Kashmir (wikidata)
- Suruli Falls: OSM → Tamil Nadu, curated → Kerala (same full name)
- Ninai Falls: OSM → Gujarat, curated → Maharashtra (same core name + category group)
- Monkey Falls: OSM → Tamil Nadu, curated → Kerala (same full name)
- Thottikallu: OSM → Karnataka, curated → Tamil Nadu (same core name + category group)
- Tithal Beach: OSM → Gujarat, curated → Maharashtra (same full name)
- Elephant Falls: OSM → Meghalaya, curated → Assam (same full name)
- Wei Sawdong Falls: OSM → Meghalaya, curated → Assam (same core name + category group)
- Usri Falls: OSM → Jharkhand, curated → West Bengal (wikidata)
- Naku La: OSM → Sikkim, curated → Assam (wikidata)
- Namika La: OSM → Ladakh, curated → Jammu and Kashmir (wikidata)
- Kempty Falls: OSM → Uttarakhand, curated → Himachal Pradesh (same core name + category group)
- Goecha La: OSM → Sikkim, curated → Assam (wikidata)

Landmark spot check: 20/20 found in the expected state.

| Landmark | Expected | Catalogue state(s) |  |
|---|---|---|---|
| Jog Falls | Karnataka | Karnataka | ✓ |
| Rohtang Pass | Himachal Pradesh | Himachal Pradesh | ✓ |
| Khardung La | Ladakh | Ladakh | ✓ |
| Marina Beach | Tamil Nadu | Tamil Nadu | ✓ |
| Mehrangarh | Rajasthan | Rajasthan | ✓ |
| Dal Lake | Jammu and Kashmir | Jammu and Kashmir | ✓ |
| Nohkalikai Falls | Meghalaya | Meghalaya | ✓ |
| Athirappilly Falls | Kerala | Kerala | ✓ |
| Chilika Lake | Odisha | Odisha | ✓ |
| Golconda Fort | Telangana | Telangana | ✓ |
| Sinhagad | Maharashtra | Maharashtra | ✓ |
| Tsomgo Lake | Sikkim | Sikkim | ✓ |
| Kanha National Park | Madhya Pradesh | Madhya Pradesh | ✓ |
| Radhanagar Beach | Andaman and Nicobar Islands | Andaman and Nicobar Islands | ✓ |
| Kedarnath Temple | Uttarakhand | Uttarakhand | ✓ |
| Konark Sun Temple | Odisha | Odisha | ✓ |
| Loktak Lake | Manipur | Manipur | ✓ |
| Sela Pass | Arunachal Pradesh | Arunachal Pradesh | ✓ |
| Dudhsagar Falls | Goa | Goa | ✓ |
| Hogenakkal Falls | Tamil Nadu | Tamil Nadu | ✓ |

## 6. Photos

| Check | Count |
|---|---|
| New places with a photo | 1817 of 12952 (14%) |
| Matched via Wikidata P18 | 1621 |
| Matched via OSM wikimedia_commons tag | 69 |
| Missing author | 0 |
| Not a free licence | 0 |
| URL not https | 0 |

Wikidata enrichment: 2563 of 2785 places with a Wikidata link received Wikidata data (92%).

Licences: CC BY-SA 4.0 813, CC BY-SA 3.0 513, Public domain 113, CC BY 2.0 97, CC BY 3.0 73, CC BY-SA 2.0 71, CC0 63, CC BY 4.0 39, CC BY-SA 2.5 17, CC BY 2.5 6

Metadata completeness across **all 2216 photos** in the merged catalogue (curated 490 + new):

| Field | Present | Missing |
|---|---|---|
| url | 2216 | 0 |
| credit | 2216 | 0 |
| license | 2216 | 0 |
| license_url | 2018 | 198 |
| description_url | 2216 | 0 |

Live re-check of 60 random photos against Wikidata/OSM right now: **60/60** are the image that source names for that exact place.

| Place | State | File | Author | Licence | Matched by |  |
|---|---|---|---|---|---|---|
| Jakhoo Temple | Himachal Pradesh | View of Jhakoo Hanuman from the Ridge.JPG | Rvbalaiyer | CC BY-SA 4.0 | wikidata:P18:Q6125155 | ✓ |
| Gandikota Fort | Andhra Pradesh | Gandikota 10.JPG | S.v.madhav | CC BY-SA 3.0 | wikidata:P18:Q17351034 | ✓ |
| Tikona Fort | Maharashtra | Tikona mid.jpg | ABP358 | CC BY-SA 4.0 | wikidata:P18:Q3633183 | ✓ |
| Sikkil Singaravaelar Temple | Tamil Nadu | Brihadeeswara.jpg | Vinayaraj | Public domain | wikidata:P18:Q7513767 | ✓ |
| Kamlang Wildlife Sanctuary | Arunachal Pradesh | Glao Glow Lake 1.jpg | Rohit Naniwadekar | CC BY-SA 3.0 | wikidata:P18:Q22231355 | ✓ |
| Kaleshwari Group of Monuments | Gujarat | Shikari Madhi.jpg | Panchalys | CC BY-SA 3.0 | wikidata:P18:Q27021231 | ✓ |
| Dalma Wildlife Sanctuary | Jharkhand | Wild Abode.jpg | Joydeep 87 | CC BY-SA 4.0 | wikidata:P18:Q12433409 | ✓ |
| Nagarjunakonda | Andhra Pradesh | Panaromic view of the buddha statue and other monu | K Sai Kanth Sharma | CC BY-SA 3.0 | wikidata:P18:Q749108 | ✓ |
| Jal Mandir | Bihar | Pawapuri - 001 Temple marking Mahavira's Passing ( | Photo Dharma from Penang, Mala | CC BY 2.0 | wikidata:P18:Q24934619 | ✓ |
| Radha Laljiu Temple | West Bengal | Lalji Temple, Bishnupur 01 06.jpg | Tarunsamanta | CC BY-SA 4.0 | OSM tag | ✓ |
| Patna Bird Sanctuary | Uttar Pradesh | Patna Bird sanctury.jpg | Viragsharma | CC BY-SA 3.0 | wikidata:P18:Q17082192 | ✓ |
| Perarignar Anna Memorial | Tamil Nadu | AnnaMemorial FullView.jpg | Rasnaboy | CC BY-SA 3.0 | wikidata:P18:Q4767341 | ✓ |

## 7. Everyday services (backend table, not bundled)

| Category | Services |
|---|---|
| hospital | 80779 |
| restaurant | 41695 |
| hotel | 27845 |
| fuel | 19609 |
| atm | 19278 |
| parking | 11382 |
| cafe | 9805 |
| pharmacy | 8184 |
| toilet | 7240 |
| police | 4613 |
| service | 4168 |
| motoShop | 2826 |
| dhaba | 1104 |
| charging | 656 |
| **Total** | 239184 |

Named in OSM: 203432; shown with brand/type label because OSM has no name: 35752. Duplicate ids: 0. Outside India's bounding box: 0.

| State/UT | Services |
|---|---|
| Kerala | 38331 |
| Karnataka | 27280 |
| Maharashtra | 25529 |
| Tamil Nadu | 21566 |
| Andhra Pradesh | 13448 |
| Telangana | 11755 |
| Uttar Pradesh | 10692 |
| Gujarat | 10558 |
| Rajasthan | 9250 |
| Delhi | 8551 |
| Madhya Pradesh | 7766 |
| Punjab | 7176 |
| West Bengal | 6537 |
| Goa | 6312 |
| Haryana | 4954 |
| Himachal Pradesh | 4074 |
| Assam | 3482 |
| Odisha | 3312 |
| Uttarakhand | 2964 |
| Bihar | 2947 |
| Jharkhand | 2227 |
| Jammu and Kashmir | 2188 |
| Ladakh | 1560 |
| Chhattisgarh | 1426 |
| Puducherry | 1149 |
| Chandigarh | 665 |
| outside state polygons | 630 |
| Meghalaya | 585 |
| Sikkim | 434 |
| Nagaland | 394 |
| Andaman and Nicobar Islands | 375 |
| Manipur | 324 |
| Arunachal Pradesh | 303 |
| Mizoram | 177 |
| Tripura | 126 |
| Dadra and Nagar Haveli and Daman and Diu | 119 |
| Lakshadweep | 18 |

## Result

**PASS**
