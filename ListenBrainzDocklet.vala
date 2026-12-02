/**
 * ListenBrainz Docklet
 *
 * Based on the Last.fm docklet
 *
 * @author quest <quest@mac.com>
 */

public static void docklet_init(Plank.DockletManager manager) {
  manager.register_docklet(typeof (ListenBrainz.ListenBrainzDocklet));
}

namespace ListenBrainz {
  /**
   * Resource path for the icon
   */
  public const string G_RESOURCE_PATH = "/com/github/sbsb3/listenbrainz";

  public class ListenBrainzDocklet : Object, Plank.Docklet {
    public unowned string get_id() {
      return "listenbrainz";
    }

    public unowned string get_name() {
      return _("ListenBrainz");
    }

    public unowned string get_description() {
      return _("A small ListenBrainz docklet");
    }

    public unowned string get_icon() {
      return "resource://" + ListenBrainz.G_RESOURCE_PATH + "/icons/listenbrainz.png";
    }

    public bool is_supported() {
      return true;
    }

    public Plank.DockElement make_element(string launcher, GLib.File file) {
      return new ListenBrainzDockItem.with_dockitem_file(file);
    }
  }
}
