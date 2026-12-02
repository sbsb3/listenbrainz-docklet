# ListenBrainz Docklet

A [ListenBrainz](https://listenbrainz.org) docklet for [Plank Reloaded](https://github.com/zquestz/plank-reloaded).

Based on [lastfm-docklet](https://github.com/zquestz/lastfm-docklet) by zquestz.

![listenbrainz-docklet-screenshot](screenshots/screenshot.webp)

## Features

- Lists recent listens submitted to ListenBrainz, led by the track playing now
- Shows the album art of the latest track as the dock icon
- Marks loved tracks with a heart
- No API key needed: just your ListenBrainz username

Album art comes from the [Cover Art Archive](https://coverartarchive.org). Listens that
ListenBrainz has matched to MusicBrainz use the exact cover ListenBrainz shows. The track
playing now (and any listen not matched yet) is looked up on MusicBrainz by artist and album.

## Dependencies

- vala
- gtk+-3.0
- libsoup-3.0
- json-glib-1.0
- plank-reloaded (>= 0.11.170)

## Installation

```bash
# Clone the repository
git clone https://github.com/sbsb3/listenbrainz-docklet.git
cd listenbrainz-docklet

# Build and install
meson setup --prefix=/usr build
meson compile -C build
sudo meson install -C build
```

## Setup

After installation, open the Plank Reloaded settings, navigate to "Docklets", and drag and drop ListenBrainz onto your dock.
Then right click it, choose Preferences, and enter your ListenBrainz username.

## Usage

- **Left click**: View list of recent listens. Click a track to open it on ListenBrainz.
- **Right click**: View your profile or adjust docklet preferences.

## License

This project is licensed under the GNU General Public License v3.0 (GPL-3.0). See the LICENSE file for details.

The ListenBrainz logo is from [metabrainz-logos](https://github.com/metabrainz/metabrainz-logos) by the MetaBrainz Foundation.

## Contributing

Contributions are welcome! Please feel free to submit a Pull Request.
