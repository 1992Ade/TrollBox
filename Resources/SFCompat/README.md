# SFCompat — icon fallbacks for the iOS 12 build

SF Symbols don't exist on iOS 12. The ios12 build ships these PNG templates
instead; `TBCompat` installs `+[UIImage systemImageNamed:]` on iOS 12 and
loads `<symbol name>.png` from here (template rendering, tinted by the caller).

Icons: [Material Design Icons](https://github.com/Templarian/MaterialDesign)
(`@mdi/svg`, Apache-2.0), rendered to 96 px PNG.

| SF Symbol name | MDI icon |
|---|---|
| `location.fill` | `near-me` |
| `shield.lefthalf.filled` | `shield-half-full` |
| `trash.fill` | `delete` |
| `shippingbox.fill` | `package-variant-closed` |
| `app.badge.fill` | `bell-badge` |
| `rectangle.expand.vertical` | `arrow-expand-vertical` |
| `eye.fill` | `eye` |
| `wrench.and.screwdriver.fill` | `tools` |
| `wifi` | `wifi` |
| `iphone` | `cellphone` |
| `info.circle.fill` | `information` |
| `chevron.right` | `chevron-right` |
| `square.fill` | `square` |
| `star.fill` | `star` |
| `plus` | `plus` |
| `mappin.slash` | `map-marker-off` |
| `scope` | `crosshairs` |
| `play.fill` | `play` |
| `stop.fill` | `stop` |
| `plus.circle.fill` | `plus-circle` |
| `star.slash` | `star-off` |
| `mappin.circle.fill` | `map-marker-circle` |
| `house.fill` | `home` |
| `briefcase.fill` | `briefcase` |
| `figure.run` | `run` |
| `graduationcap.fill` | `school` |
