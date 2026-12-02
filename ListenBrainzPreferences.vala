using Plank;

namespace ListenBrainz {
  public class ListenBrainzPreferences : DockItemPreferences {
    [Description(nick = "username", blurb = "ListenBrainz username")]
    public string Username { get; set; default = ""; }

    [Description(nick = "max-entries", blurb = "Max number of listens to show")]
    public int MaxEntries { get; set; default = 10; }

    [Description(nick = "rounded-corners", blurb = "Round the corners of the dock icon")]
    public bool RoundedCorners { get; set; default = false; }

    public ListenBrainzPreferences.with_file(GLib.File file) {
      base.with_file(file);
    }

    protected override void reset_properties() {
      Username = "";
      MaxEntries = 10;
      RoundedCorners = false;
    }
  }
}
