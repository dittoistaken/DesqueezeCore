# DesqueezeCore

Full-resolution anamorphic desqueeze for Apple platforms (iOS 17+, macOS 14+), in Swift.

Anamorphic lenses squeeze a wide field sideways onto the sensor. DesqueezeCore stretches the frame back
to its real aspect ratio, straight from RAW (ARW, DNG, …), HEIC or JPEG, and keeps the metadata intact.
It is the engine of [UnSqueeze](https://dittoistaken.github.io/unsqueeze-site/), an iPhone app.

- **Sensor-space geometry.** The stretch happens before the EXIF orientation is applied, so portrait frames
  and Vertiscope (lens rotated 90°) setups stretch along the right axis.
- **Low memory.** Output is rendered in strips and encoded with ImageIO: about 0.8 GB peak for a 61 MP ARW
  to JPEG, instead of about 1.8 GB for a whole-image Core Image render.
- **Clean metadata.** EXIF, EXIF Aux, GPS, TIFF and IPTC are kept; RAW-only vendor blocks (MakerNote, DNG)
  are dropped. Pixels are baked upright (Orientation 1), pixel dimensions match the output, and the TIFF
  Software tag marks the file so it is never desqueezed twice.
- **Story layouts.** `StoryComposer` stacks 2–5 wide frames into one 9:16 image.

## Install

Swift Package Manager:

```swift
.package(url: "https://github.com/dittoistaken/DesqueezeCore.git", branch: "main")
```

## Use

```swift
import DesqueezeCore

let source = SourceImage(url: rawURL)                      // RAW is detected from the file extension
let settings = DesqueezeSettings(ratio: 1.33)              // 1.33x, horizontal squeeze
let result = try await DesqueezeRenderer.shared.render(
    source, settings: settings, format: .jpeg, into: outputDirectory
)
print(result.url, result.pixelSize)
```

`AnamorphicPreset.all` lists common lens ratios (1.33x, 1.5x, 1.6x, 1.8x, 2x).
`DesqueezeGeometry` holds the pure geometry if you only need output sizes.

## Test

```sh
swift test
```

## License

MIT
