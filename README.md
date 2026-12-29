# Ski Weather

iPhone weather app (SwiftUI, iOS 17+) with live data from your own Tempest sensor, radar, hourly and 10-day forecasts, severe weather alerts and widgets.

## Connect your Tempest
1. In the app: **Locations → Connect my Tempest**.
2. Create a personal access token at https://tempestwx.com/settings/tokens and paste it in.

The token is stored in the iPhone's Keychain and only sent to Tempest. Never commit it to this repo.

## Data sources
| What | Source |
|---|---|
| Current conditions at your station, live wind, rain, lightning, 24-hour history | Your Tempest (WebSocket + REST) |
| Hourly and 10-day temperatures and rain chance | Blend of National Weather Service, National Blend of Models, ECMWF and Open-Meteo |
| Sky condition, visibility | Open-Meteo |
| Comparison reading | Nearest airport station (Aviation Weather Center) |
| Severe alerts | National Weather Service (US) |
| Radar (national, single site, wind), storm tracks | NWS, via Iowa State University |
| Future radar (3 hours) | NOAA HRRR, via Iowa State University |
| Backup radar | RainViewer |

Tempest's API always returns metric values, whatever units the Tempest app is set to. The app converts them for display.

## Accuracy
Each source's temperatures 3-12 hours ahead are saved and later compared with what the Tempest measured. After 24 checks the app corrects each source's usual error and weights sources by how close they've been. History is only gathered while the app is used.

Storm motion in the Iowa State feed is the direction a storm comes FROM. `StormCell.heading` flips it.

## Building
GitHub Actions builds on every push to `main`. With the secrets `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_CONTENT` and `APPLE_TEAM_ID` it signs and uploads to TestFlight. Every build also publishes an unsigned IPA on the Releases page, for installing with Sideloadly or AltStore.

Signing reuses the shared certificate in `signing/dev.p12.enc`. The workflow stops rather than create a new one if it can't decrypt that file.

Bundle IDs: `com.skistudio.weather`, `com.skistudio.weather.widget`. App Group: `group.com.skistudio.weather`.
