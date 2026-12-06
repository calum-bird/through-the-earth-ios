<img src="ThroughTheEarth/Assets.xcassets/AppIcon.appiconset/icon-1024.png" width="64" height="64" alt="">

# Through the Earth

An iOS camera app that shows where the world's cities are by looking straight through the planet.
Point at the floor and you are looking at the far side of the Earth. Fully offline.

## Run

```sh
brew install xcodegen
echo 'DEVELOPMENT_TEAM = <your team id>' > Signing.local.xcconfig   # only needed for a real device
xcodegen generate
open ThroughTheEarth.xcodeproj
```

The simulator has no camera or motion sensors, so drag to look around.

Xcode Cloud generates the project the same way, in `ci_scripts/ci_post_clone.sh`.

## Layout

| Folder | What lives there |
|---|---|
| `App` | Entry point, performance logging |
| `Geo` | Sphere maths, the pinhole camera, 3D clipping |
| `Model` | City and map data, search, app state |
| `Sensors` | Orientation, location, camera |
| `Render` | Metal map, label layout, label layers, the frame loop |
| `UI` | SwiftUI controls |

## Data

`python3 tools/build_data.py <raw-dir> ThroughTheEarth/Data` rebuilds the bundled data; see the script for sources.

Places from [GeoNames](https://www.geonames.org/) (CC BY 4.0). Map from [Natural Earth](https://www.naturalearthdata.com/) (public domain). Stars and constellations from [d3-celestial](https://github.com/ofrohn/d3-celestial) (BSD 3-Clause).
