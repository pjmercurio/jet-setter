<h1 align="center">Jet Setter <img src="docs/logo.png" alt="Jet Setter logo: a plane flying around a globe" height="40" align="top"></h1>

A macOS menu bar app for finding cheap flights, in the spirit of the big
flight-search sites: search a route on Google Flights, compare Best / Cheapest /
Fastest, and watch prices. It also
follows flights live with cockpit-style gauges, and keeps every flight you've
taken in Flight Atlas, a globe of your travels with statistics.

<p align="center">
  <img src="docs/screenshots/atlas.png" alt="Flight Atlas: past flights on a globe with statistics" width="100%">
</p>

<table align="center">
  <tr>
    <td align="center" width="50%"><b>My Upcoming</b><br><br><img src="docs/screenshots/upcoming.png" alt="My Upcoming: flights from your calendar on a map"></td>
    <td align="center" width="50%"><b>Live tracking</b><br><br><img src="docs/screenshots/tracking.png" alt="Live tracking with cockpit gauges"></td>
  </tr>
</table>

<table align="center">
  <tr>
    <td align="center" width="50%"><b>Search</b><br><br><img src="docs/screenshots/search.png" alt="Search results"></td>
    <td align="center" width="50%"><b>History</b><br><br><img src="docs/screenshots/history.png" alt="History: past flights at a glance"></td>
  </tr>
</table>

## Tabs

Search is always there; Watching, My Upcoming, Tracking and History appear
once they have something in them.

- **Search:** From starts at the airport nearest you (using your Mac's
  location once; click it to change). From/To have city and airport autocomplete (a city searches all
  its airports), return or one way, dates, adults and cabin. Results have
  Best, Cheapest and Fastest tabs (Best weighs price against travel time), a
  stops filter, and per-flight details. **View on Google** opens the search on
  Google Flights to pick a return and book. Searching needs a SerpApi key.
- **Watching:** tap the eye on a search to watch its price. Google Flights is
  checked once a day (one SerpApi search a day per watched trip, about 30 a
  month). Each trip has a
  price history graph (click its sparkline or **History**). You get a
  notification on a new low (at least 3% under the previous one). The menu bar
  shows the biggest drop, e.g. `↓$241`.

- **My Upcoming:** flights found in your calendars for the next year, such as
  "Flight to Denver (UA 1234)" events added from email, or events with a flight
  number and airports, with a countdown to each. Each one links to a
  flight-status search and to the event in Calendar. Needs Calendar access;
  nothing leaves your Mac.
- **History:** a small map of your past flights, headline totals, recent
  flights, and buttons to open Flight Atlas or add a flight.
- **Flight Atlas** (🌍 next to the gear; the globe shows your side of the
  world): a resizable window with your past flights on a globe or flat map, with totals
  (distance, time in the air, airports, countries, airlines), flights per year,
  top airports, airlines, routes and aircraft, and the full list. Import a CSV or Excel (.xlsx) file
  (Flightradar24, Flighty and OpenFlights exports work as they are; otherwise
  columns named Date, From, To and optionally Airline, Flight, Departs,
  Arrives, Aircraft, Registration, Seat, Class, Notes), drop one on the window,
  or find past flights in your calendars. Importing a file again (or an
  updated one) adds only flights that aren't there yet. Add a single flight
  with **Add Flight**, and double-click one in the list to edit it. Export the
  history as CSV. With
  **Auto-add completed flights to Flight Atlas** on in Settings, flights you
  track live and calendar flights are added once they've landed. Click an
  airport to show only its flights.
- **Screen saver:** Settings › Screen Saver › **Install** adds a Flight Atlas
  screen saver to System Settings › Screen Saver (and to Screen Savior's menu,
  if you use it). It flies each route you've taken once, on a globe or a flat
  map: a small plane draws the line, and on landing a few photos you took there
  during that trip fly out and fade away before the next route. Trips that look
  like holidays (a few nights away from home) come up more than flights home.
  With **Show photos from each trip** on, Jet Setter asks for Photos access and
  keeps small copies of the chosen photos in
  `~/Library/Application Support/Jet Setter/Screen Saver`, picking new ones daily.
- **Tracking:** every flight you track live, on one map with a list below.
  Click a plane or a row to slide over to its live page. Flights drop off an
  hour after landing (or after a day and a half); hover a row and click ✕ to
  stop tracking one.
- **Live tracking:** type a flight number (`UA 1`, `BA286`, `UAL1`) at the top
  of the Search or Tracking tab, or click **Track live** on a calendar flight within a day of
  departure. Shows the plane on a map with the path flown so far, altitude,
  speed, heading and vertical speed as gauges (right-click them for Classic,
  Vintage, Glassmorphism, Minimal or Rolling Drums styles); click
  the Aircraft box for facts and specs of the type, and the Registration box
  for a photo of the plane and details of this flight. Distance left and a
  rough landing time, updated every 15
  seconds. Uses free community ADS-B data (no key): planes show up once their
  transponder is on and near a receiver, so they can go unseen over oceans.

## Data

Fares come from Google Flights through SerpApi. Add its key in **Settings** (gear
menu); it's saved in a private file (readable only by you) in
`~/Library/Application Support/Jet Setter/keys.json`.

| | Used for | Notes |
| --- | --- | --- |
| [SerpApi](https://serpapi.com) (Google Flights) | Route searches and watched prices | Google Flights results with Google's price insight (low/typical/high). Free plan: 250 searches a month; Settings shows how many are left. Round trips list outbound flights with the round-trip price. |

Flight Atlas history is kept in
`~/Library/Application Support/Jet Setter/history.json` and never leaves your Mac
(export it as CSV from the Atlas's More menu).

Airport/city autocomplete, city and airline names, and airline logos come from
Travelpayouts' public endpoints and need no key.

Live tracking uses [adsb.lol](https://adsb.lol) for positions,
[OpenSky Network](https://opensky-network.org) for the path flown, and
[adsb.lol's route database](https://vrs-standing-data.adsb.lol) and
[adsbdb](https://www.adsbdb.com) for routes and aircraft (with
[hexdb.io](https://hexdb.io) as a backup), all free with no key. Aircraft
photos come from airport-data.com via adsbdb. When they
disagree, the route that fits where the plane actually is wins; before the
plane is seen, adsb.lol's is used.

## Build

Open `JetSetter.xcodeproj` in Xcode (26+) and run the JetSetter scheme, or:

    ./build_app.sh            # Release build -> build/Jet Setter.app
    ./build_app.sh --install  # also copies to /Applications and launches it

The app is signed to run locally (ad-hoc).

## Layout

    JetSetter/
      App/        entry point, menu bar item and popover, tabs, settings window
      Model/      places, trips, offers, API keys, search and alert stores,
                  calendar flights, live tracking, trip history, aircraft types
      Services/   SerpApi, autocomplete and directories,
                  live flight data, spreadsheet import (CSV and .xlsx)
      Views/      search, results, alerts, upcoming,
                  tracking and live flight pages, gauges, Flight Atlas
    Config/       Info.plist and entitlements
    tools/        app icon and logo generator (make_app_icon.sh)
