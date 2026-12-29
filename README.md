# weather-stocks-XTeink-inkapp
XTeink inkapp that displays weather and S&amp;P500 as screensaver. Tested on XTeink X4 Classic
# Weather-Stock for the XTeink X4

A lock screen app for XTeink X4 e-readers. It shows the local weather and a one-month S&P 500 chart, and updates every two hours.

Tested on the X4 Classic with the stock firmware.

## What it shows

- **Weather:** current conditions and a three-day forecast for the place you choose, from [Open-Meteo](https://open-meteo.com). No account needed.
- **S&P 500:** the latest close, the day and month change, and a one-month chart, from the St. Louis Fed's [FRED](https://fred.stlouisfed.org) data service. This needs a free FRED API key (see below).

The app goes online every two hours, around the clock. If a download fails, it tries again at the next hourly wake. The S&P 500 figures are daily closes, so the chart changes once per trading day, in the evening.

## Where to find things on the X4 Classic

Both are on the reader's home screen:

- **Folder:** where you find the installable file, `weather-stock-0.5.0.xtapp`, after copying it to the card.
- **InkApp:** where you find the app, **Weather-Stock**, once it's installed.

## Install

1. Download `weather-stock-0.5.0.xtapp` from the [Releases](../../releases) page. If Windows saves it as `.bin`, rename it back to `weather-stock-0.5.0.xtapp`.
2. Get the reader's microSD card onto your computer, either way:
   - **USB:** connect the reader with a USB cable and put it in USB mode.
   - **Card reader:** turn off the reader, take out the microSD card and put it in a card reader on your computer.
3. Copy the file to the top level of the card. Don't put it inside the `XTApps` folder.
4. Eject the card in Windows. Then exit USB mode, or put the card back in the reader and turn it on.
5. On the reader's home screen, open **Folder**, find `weather-stock-0.5.0.xtapp` and open it to install it.
6. Open **Weather-Stock** from **InkApp** on the home screen. The first time, it shows how to set your location. Opening it also creates the folder `XTApps/wxmarket/files` on the card, where your settings files go.

To add the settings files below, get the card onto your computer the same way as in step 2.

### Updating from an older version

Install the new file the same way. It replaces the old app, including one named "Weather + S&P," and keeps your `location.txt` and `fredkey.txt`. Then open the app and check that the screensaver is still on. You can delete older `.xtapp` files from the card.

## Set your location

The app has no built-in location. You tell it where you are with a small text file.

1. Open Notepad and type your town on the first line, with its state or country after a comma:

   ```
   Denver, CO
   ```

   Other ways that work:

   | You type | Notes |
   |---|---|
   | `Lisbon, Portugal` | Any town, with its region or country after the comma |
   | `80202` | A postal code |
   | `39.7392, -104.9903` | Latitude and longitude, latitude first. Negative numbers are south and west |
   | `39.7392, -104.9903 Home` | Text after the numbers is the name shown on screen |

   Temperatures are in °F and wind in mph. For °C and km/h, add a second line with just `C`.

2. Save the file as `location.txt`.
3. With the card on your computer, open `XTApps/wxmarket/files`. If you don't see that folder, open the app once first. If it's still missing, create it.
4. Put `location.txt` in that folder.
5. Eject the card, put it back in the reader if you took it out, open the app with Wi-Fi turned on and press **OK** to update.

If the town name finds the wrong place, use latitude and longitude instead. You can copy them from a map site: in Google Maps, right-click the spot and click the numbers at the top of the menu.

## Get a FRED key (for the S&P chart)

Without a key, the weather still works but the chart won't load.

1. Sign up or log in at [fredaccount.stlouisfed.org](https://fredaccount.stlouisfed.org) and request a key on the **API Keys** page. It's free.
2. Open Notepad, paste in only the key, and save the file as `fredkey.txt`.
3. With the card on your computer, open `XTApps/wxmarket/files`.
4. Put `fredkey.txt` in that folder, next to `location.txt`.
5. Eject the card, put it back in the reader if you took it out, open the app and press **OK** to update.

Keep your key to yourself. It's stored as plain text on the card, so remove the file before lending the card to anyone.

## Use

- **Any arrow button:** turns the screensaver on or off. When it's on, the bottom line reads "Any arrow: screensaver off."
- **OK:** updates the data now.
- Lock the reader to show the screen.

## Troubleshooting

| Bottom line starts with | What it means |
|---|---|
| `Weather, no location` | The app didn't find `location.txt`. Check the folder and the file name. |
| `location.txt: no place` | The town wasn't found. Check the spelling, or use latitude and longitude. |
| `location.txt: latitude` or `longitude` | The numbers are out of range. Latitude goes first. |
| `Place lookup failed` or `Weather download failed` | The reader couldn't reach Open-Meteo. Check Wi-Fi and press **OK** again. |
| `S&P, no key` | The app didn't find `fredkey.txt`. Check the folder and the file name. |
| `fredkey.txt has no 32-character key` | The file is there, but the key in it isn't valid. |
| `S&P with key` | The key was used but the download failed. Try **OK** again later. |

If an older version doesn't go away after updating, leave the InkApp section and reopen it, or restart the reader.

## Battery

The reader wakes briefly every hour while the screensaver is on, but the app only goes online every two hours, or after you change `location.txt`.

## Build from source

You only need this to change the app. It needs Python 3 with the `cryptography` and `Pillow` packages.

1. Edit the files in `src/`: `core.lua` (data, schedule and drawing), `app.lua` (the app) and `lock.lua` (the lock screen).
2. Run `python bundle.py`. It builds `index.lua` and `lockscreen.lua`, which each get a copy of `core.lua`.
3. Run `python pack.py`. It writes `dist/weather-stock-0.5.0.xtapp`, using the version number in `manifest.json`.

The package format and the reader's public key come from the community's reverse engineering of the firmware, in [kycube/x4pro-emu](https://github.com/kycube/x4pro-emu) and [omer-faruq-xteink/touch-licorice-apps](https://github.com/omer-faruq-xteink/touch-licorice-apps), both MIT licensed. Their packing tools are in `tools/`, with their licenses.

## Credits

Weather data by [Open-Meteo.com](https://open-meteo.com) (CC BY 4.0). S&P 500 data from FRED, Federal Reserve Bank of St. Louis. This app isn't made or endorsed by either.

## License

MIT. See [LICENSE](LICENSE).
