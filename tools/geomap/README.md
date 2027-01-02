# geomap: real places as flyable maps, from free open data

Turns a square of a real place (a street, a park, a village) into a `.fpvmap`: the real
terrain, buildings with their roofs, trees, benches, lamps, walls and fences, with the
aerial photo on the ground. Accuracy of shapes and positions comes first, looks second.

```
pip install -r tools/geomap/requirements.txt
python3 tools/geomap/fetch.py tools/geomap/places/vienna_modenapark.json DATA/vienna
python3 tools/geomap/build.py tools/geomap/places/vienna_modenapark.json DATA/vienna out.fpvmap --report report.json
python3 tools/geomap/check.py tools/geomap/places/vienna_modenapark.json DATA/vienna out.fpvmap report.json check/
```

Drop the `.fpvmap` on the game window (or import it in the map editor) to fly it.

## Where the data comes from

| What | South Tyrol | Vienna | Anywhere |
|---|---|---|---|
| Terrain, surface (laser scan) | Province geoportal, 0.5 m, CC0 | BEV ALS 1 m (2023), CC BY 4.0 | national laser scans where open |
| Building outlines | OpenStreetMap (ODbL) | Flächen-Mehrzweckkarte / Baukörpermodell, CC BY 4.0 | OpenStreetMap |
| Trees | found in the canopy model | city tree register (BAUMKATOGD), CC BY 4.0 | canopy model, OSM `natural=tree` |
| Benches, lamps, bins, fences | OpenStreetMap | OpenStreetMap + city walls layer | OpenStreetMap |
| Aerial photo (ground picture) | Province orthophoto 2023, CC BY 4.0 | basemap.at, CC BY 4.0 | national orthophotos |

Not used: Google Street View, Google Earth and Google's Photorealistic 3D Tiles. Google's
terms forbid creating content from them ("3D objects ... extracted, traced, or otherwise
derived by hand or machine from Photorealistic 3D Tiles" are not allowed), and they may not
be cached or used offline.

## Method

The same idea as TU Delft's 3DBAG (footprints + laser points -> roofs) and Vienna's own
LOD2.1 roof model (prototype roof shapes fitted into footprints and the surface model):

1. **Terrain**: the laser terrain model averaged onto a 2 m height grid (`terrain` in the map
   file). The game draws it with the aerial photo and collides with two prisms per cell.
2. **Outlines**: OpenStreetMap outlines are lined up with the laser scan first (one shift
   for the whole area, then a nudge under 2 m per building), because they are traced by hand
   over older photos. City survey outlines are used as they are.
3. **Roofs**: inside each footprint the surface model is fitted with flat, shed, gable
   (both directions) and hip roofs (robust least squares, outliers such as chimneys and
   overhanging trees left out; the simplest model that fits wins). If none fits within
   0.45 m, the roof is a small triangle grid read from the surface model. Each building
   becomes `column` shapes (convex pieces with sloping tops), so walls and roofs collide
   exactly as drawn.
4. **Trees**: the register's trunks with height and crown measured in the canopy model;
   elsewhere local maxima of the canopy model in a window that grows with tree height
   (Popescu and Wynne 2004), crowns by watershed.
5. **Objects** from OpenStreetMap at their mapped positions; sizes that the data does not
   give (a lamp's height, a bench's facing) are standard values, listed in the report.

## Checks (`check.py`)

Roofs against the surface model, terrain against the full-resolution terrain model,
OpenStreetMap outlines against the city's survey, and the tree finder against the tree
register inside the park, where the register lists every tree. The last two use data the
build did not use.

## Licences

CC BY 4.0 sources need their names in the map's credits; OpenStreetMap needs
"© OpenStreetMap contributors" (a map made from it is a produced work under the ODbL).
Each place file carries the attribution text, and the map file's description repeats it.
