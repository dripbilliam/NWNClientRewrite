# Static terrain preview

Run from the repository root with an installed game and a prepared Godot client. The preview reads the module's ARE and the tileset's SET, then loads each distinct tile model once. It never joins a server. Drag with the left mouse button to orbit and scroll to zoom.

```powershell
$preview = '.\godot-client\tools\custom-renderer\run.ps1'
& $preview -Options @('--area=dense_a')
& $preview -Options @('--area=dense_a', '--check')
& $preview -Options @('--area=dense_a', '--bench=grouped')
& $preview -Triangle -Options @('--check')
```

The launcher selects the largest non-primary display for every graphical run and stops if none is available. The defaults use the same local installation and GodotFeedback1.mod as native-area.ps1. Override them with `--install=<game root>` and `--module=<archive>` in the options array. Leave out `--area` to draw a single tile.

Use `--check` for two views and a return to the original angle. Each view must have identical pixel bytes with individual and grouped draws. The return must restore the first frame. This checks instancing against the same custom shaders. It cannot verify material or lighting parity with the gameplay client.

## December 18, 2026

On the RTX 5070 Ti with Godot 4.7.2, Forward+ and Vulkan, both image comparisons passed for the following areas.

| Area | Tiles | Unique models | Triangles | Individual draws | Grouped draws |
| --- | ---: | ---: | ---: | ---: | ---: |
| GodotFeedback1.mod / dense_a | 100 | 1 | 36,100 | 2,500 | 25 |
| Chapter1.nwm / graveyard | 64 | 32 | 17,603 | 1,062 | 531 |

The six dense_a runs below each used a fresh hidden window at 960×720, VSync disabled. Future runs use a visible secondary display, so collect fresh controls before comparing timings. Select `--bench=individual` or `--bench=grouped` in the order shown. Each invocation runs the image checks first. Each phase discards 60 warmup frames, then records 300 intervals between consecutive `frame_post_draw` callbacks. The camera rotates through one full turn in the second phase. Both phases submit all terrain every frame. Columns are milliseconds and include engine scheduling and waits.

| Run | Mode | Idle mean | p95 | p99 | Orbit mean | p95 | p99 |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | individual | 1.470 | 2.880 | 3.028 | 1.490 | 2.868 | 3.006 |
| 2 | grouped | 0.822 | 2.851 | 3.429 | 1.018 | 2.873 | 3.312 |
| 3 | grouped | 0.269 | 0.513 | 2.467 | 0.249 | 0.476 | 1.843 |
| 4 | individual | 0.727 | 1.439 | 2.680 | 0.783 | 1.691 | 2.851 |
| 5 | individual | 0.801 | 1.814 | 2.803 | 0.775 | 1.698 | 2.805 |
| 6 | grouped | 1.792 | 2.948 | 3.224 | 0.772 | 2.872 | 3.002 |

Fewer draw commands produced no reliable frame-time improvement here. The variation across processes exceeds the difference between the median orbit means. These runs omit actors, placeables, gameplay shadows, effects, and simulation. They measure neither GPU execution time nor the live movement penalty.

## Static sun shadows

Use the right mouse button to rotate the sun. The default `--sun=off` skips shadow mapping. Both enabled modes cover the fixed terrain bounds with one 2048×2048 directional depth map. The `cached` mode rebuilds it when the light turns and reuses it when the camera turns. The `redraw` control rebuilds the same map every frame. This assumes immutable terrain. Moving casters and the client's point lights are outside this test.

```powershell
$area = @('--module=Z:/FullDecomp/NwnRootInstall/data/nwm/Chapter1.nwm', '--area=graveyard')
& $preview -Options ($area + @('--sun=cached', '--check'))
& $preview -Options ($area + @('--sun=redraw', '--bench=grouped'))
& $preview -Options ($area + @('--sun=cached', '--bench=grouped'))
```

On December 18, six visible runs on the secondary monitor used the same hardware, resolution, timing method and camera path as above. The order was redraw, cached, cached, redraw, redraw, cached. All six initial images matched byte for byte. Each run checked that shadows changed the image, that a fresh map matched after camera and light turns, and that restoring the light restored the image. The graveyard had 440 placed caster surfaces.

Each timing column below is the median of three runs, in milliseconds. Depth passes count both phases including warmup, after the image checks populated the cache.

| Custom mode | Depth passes | Idle mean | p95 | p99 | Orbit mean | p95 | p99 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Redraw | 720 | 0.950 | 1.713 | 2.351 | 0.941 | 1.579 | 2.263 |
| Cached | 0 | 0.776 | 1.337 | 2.282 | 0.787 | 1.561 | 2.228 |

Caching saved about 0.15 ms on average during the orbit in this preview. The high percentiles varied across runs. This comparison isolates redraws within the custom renderer. It gives no speedup estimate against the Godot client.
