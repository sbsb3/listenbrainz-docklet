using Soup;
using Json;

namespace ListenBrainz {
  /**
   * Represents a ListenBrainz listen
   */
  public class Track : GLib.Object {
    public string artist_name { get; set; default = ""; }
    public string track_name { get; set; default = ""; }
    public string album_name { get; set; default = ""; }
    public string recording_mbid { get; set; default = ""; }
    public string recording_msid { get; set; default = ""; }
    public string release_group_mbid { get; set; default = ""; }
    // Release whose Cover Art Archive image ListenBrainz picked, and that image's id
    public string caa_release_mbid { get; set; default = ""; }
    public int64 caa_id { get; set; default = 0; }
    public int64 timestamp { get; set; default = 0; }
    public bool is_now_playing { get; set; default = false; }
    public bool is_loved { get; set; default = false; }

    public Track() {
      GLib.Object();
    }

    public string to_string() {
      return (is_now_playing ? "♪ " : "") + @"$artist_name - $track_name" + (is_now_playing ? " ♪" : "");
    }

    /**
     * True when MusicBrainz data gives this listen a cover without a search
     */
    public bool has_mapped_cover() {
      return (caa_release_mbid.length > 0 && caa_id != 0) || release_group_mbid.length > 0;
    }
  }

  /**
   * Client for the ListenBrainz API, with cover art from the Cover Art
   * Archive.
   *
   * Runs entirely on the GLib main loop; not thread-safe.
   */
  public class ListenBrainzClient : GLib.Object {
    private const string API_BASE = "https://api.listenbrainz.org/1/";
    private const string CAA_BASE = "https://coverartarchive.org/";
    private const string MUSICBRAINZ_BASE = "https://musicbrainz.org/ws/2/";
    private const int CACHE_SIZE_MULTIPLIER = 3;
    private const uint REQUEST_TIMEOUT_SECONDS = 30;
    // Feedback lookups put the MBIDs in the query string; keep URLs short
    private const int FEEDBACK_BATCH_SIZE = 50;
    // MusicBrainz allows one request per second per client
    private const int64 MUSICBRAINZ_INTERVAL_US = 1100 * 1000;
    // Minimum search score to accept a release group as the listened album
    private const int MUSICBRAINZ_MIN_SCORE = 90;

    private Soup.Session session;
    private GLib.Cancellable cancellable;

    private int max_cache_size = 30;
    private Gee.HashMap<string, Gdk.Pixbuf> image_cache;
    // "artist\nalbum" -> release group MBID, "" when MusicBrainz has no match
    private Gee.HashMap<string, string> release_group_cache;
    private int64 last_musicbrainz_request = 0;

    public ListenBrainzClient() {
      session = new Soup.Session();
      session.timeout = REQUEST_TIMEOUT_SECONDS;
      // MusicBrainz rejects requests without a meaningful user agent
      session.user_agent = "listenbrainz-docklet/" + Config.VERSION;
      cancellable = new GLib.Cancellable();
      image_cache = new Gee.HashMap<string, Gdk.Pixbuf> ();
      release_group_cache = new Gee.HashMap<string, string> ();
    }

    /**
     * Cancels all in-flight requests. One-way: the client rejects any
     * further requests afterwards, so only call this on teardown.
     */
    public void cancel_all() {
      cancellable.cancel();
    }

    /**
     * Updates cache size based on user preferences
     */
    public void update_cache_size(int max_entries) {
      max_cache_size = max_entries * CACHE_SIZE_MULTIPLIER;

      if (image_cache.size > max_cache_size) {
        image_cache.clear();
      }
    }

    /**
     * Fetches the user's recent listens, led by the track playing now
     */
    public async Gee.ArrayList<Track> get_recent_tracks(string username, int limit) throws Error {
      if (username.length == 0) {
        throw new IOError.INVALID_ARGUMENT("Username is required");
      }

      var user_base = API_BASE + "user/" + Uri.escape_string(username, null, false) + "/";

      var playing_root = yield get_json(user_base + "playing-now");
      var playing = parse_listens(playing_root, 1);

      var listens_root = yield get_json(user_base + "listens?count=" + limit.to_string());
      var tracks = parse_listens(listens_root, limit);

      if (playing.size > 0) {
        var now = playing[0];
        now.is_now_playing = true;

        // Playing-now listens carry no MusicBrainz mapping; borrow it when
        // the track was also just scrobbled
        if (tracks.size > 0 && is_same_track(now, tracks[0])) {
          copy_mapping(tracks[0], now);
        }

        tracks.insert(0, now);

        if (tracks.size > limit) {
          tracks.remove_at(tracks.size - 1);
        }
      }

      return tracks;
    }

    /**
     * Marks the tracks the user loved on ListenBrainz. Feedback is keyed by
     * recording MBID when MusicBrainz matched the listen, else by the
     * listen's MessyBrainz id.
     */
    public async void load_loved_state(string username, Gee.ArrayList<Track> tracks) throws Error {
      var loved = new Gee.HashSet<string> ();
      var url_base = API_BASE + "feedback/user/" + Uri.escape_string(username, null, false)
        + "/get-feedback-for-recordings";

      for (int start = 0; start < tracks.size; start += FEEDBACK_BATCH_SIZE) {
        var mbids = new Gee.ArrayList<string> ();
        var msids = new Gee.ArrayList<string> ();

        for (int i = start; i < tracks.size && i < start + FEEDBACK_BATCH_SIZE; i++) {
          var track = tracks[i];
          if (track.recording_mbid.length > 0) {
            mbids.add(track.recording_mbid);
          }
          if (track.recording_msid.length > 0) {
            msids.add(track.recording_msid);
          }
        }

        if (mbids.size == 0 && msids.size == 0) {
          continue;
        }

        var url = new StringBuilder(url_base);
        url.append("?recording_mbids=").append(string.joinv(",", mbids.to_array()));
        url.append("&recording_msids=").append(string.joinv(",", msids.to_array()));

        var root = yield get_json(url.str);
        var feedback = get_json_array_member(root, "feedback");
        if (feedback == null) {
          continue;
        }

        feedback.foreach_element((array, index, element) => {
          if (element.get_node_type() != Json.NodeType.OBJECT) {
            return;
          }
          var item = element.get_object();
          if (get_json_int_member(item, "score") != 1) {
            return;
          }
          var mbid = get_json_string_member(item, "recording_mbid");
          var msid = get_json_string_member(item, "recording_msid");
          if (mbid.length > 0) {
            loved.add(mbid);
          }
          if (msid.length > 0) {
            loved.add(msid);
          }
        });
      }

      foreach (var track in tracks) {
        track.is_loved = (track.recording_mbid.length > 0 && loved.contains(track.recording_mbid))
          || (track.recording_msid.length > 0 && loved.contains(track.recording_msid));
      }
    }

    /**
     * Finds release groups on MusicBrainz for listens ListenBrainz has not
     * matched yet (always the case for the track playing now), so they get
     * cover art too. Results are cached per album, so polling repeats no
     * search; requests are spaced to respect MusicBrainz's rate limit.
     */
    public async void resolve_missing_covers(Gee.ArrayList<Track> tracks) throws Error {
      foreach (var track in tracks) {
        if (track.has_mapped_cover() || track.album_name.length == 0) {
          continue;
        }

        var key = track.artist_name + "\n" + track.album_name;
        if (!release_group_cache.has_key(key)) {
          yield wait_for_musicbrainz();
          // An error propagates before the cache is written, so the
          // search is retried on the next poll
          release_group_cache[key] = yield search_release_group(track.artist_name, track.album_name);
        }

        track.release_group_mbid = release_group_cache[key];
      }
    }

    private async void wait_for_musicbrainz() {
      var wait_us = last_musicbrainz_request + MUSICBRAINZ_INTERVAL_US - GLib.get_monotonic_time();
      if (wait_us > 0) {
        GLib.Timeout.add((uint) (wait_us / 1000) + 1, () => {
          wait_for_musicbrainz.callback();
          return false;
        });
        yield;
      }
      last_musicbrainz_request = GLib.get_monotonic_time();
    }

    private async string search_release_group(string artist, string album) throws Error {
      var query = "releasegroup:" + lucene_quote(album) + " AND artist:" + lucene_quote(artist);
      var url = MUSICBRAINZ_BASE + "release-group/?fmt=json&limit=1&query="
        + Uri.escape_string(query, null, false);

      var root = yield get_json(url);
      var groups = get_json_array_member(root, "release-groups");
      if (groups == null || groups.get_length() == 0) {
        return "";
      }

      var first = groups.get_element(0);
      if (first.get_node_type() != Json.NodeType.OBJECT) {
        return "";
      }

      var group = first.get_object();
      if (get_json_int_member(group, "score") < MUSICBRAINZ_MIN_SCORE) {
        return "";
      }

      return get_json_string_member(group, "id");
    }

    private static string lucene_quote(string text) {
      return "\"" + text.replace("\\", "\\\\").replace("\"", "\\\"") + "\"";
    }

    private static bool is_same_track(Track a, Track b) {
      return a.track_name == b.track_name && a.artist_name == b.artist_name;
    }

    private static void copy_mapping(Track from, Track to) {
      to.recording_mbid = from.recording_mbid;
      to.recording_msid = from.recording_msid;
      to.release_group_mbid = from.release_group_mbid;
      to.caa_release_mbid = from.caa_release_mbid;
      to.caa_id = from.caa_id;
    }

    /**
     * GETs a URL and returns its JSON object
     */
    private async Json.Object get_json(string url) throws Error {
      var msg = new Soup.Message("GET", url);
      if (msg == null) {
        throw new IOError.INVALID_ARGUMENT("Invalid URL: %s", url);
      }

      var response = yield session.send_and_read_async(msg, Priority.DEFAULT, cancellable);

      if (msg.status_code != 200) {
        throw new IOError.FAILED("Request to %s failed with status %u: %s",
                                 msg.uri.get_host(), msg.status_code, msg.reason_phrase);
      }

      var parser = new Json.Parser();
      parser.load_from_data((string) response.get_data(), (ssize_t) response.get_size());

      var root = parser.get_root();
      if (root == null || root.get_node_type() != Json.NodeType.OBJECT) {
        throw new IOError.INVALID_DATA("Invalid JSON response");
      }

      return root.get_object();
    }

    /**
     * Parses the listens of a listens or playing-now response
     */
    private Gee.ArrayList<Track> parse_listens(Json.Object root, int limit) throws Error {
      var payload = get_json_object_member(root, "payload");
      if (payload == null) {
        throw new IOError.INVALID_DATA("No payload in response");
      }

      var tracks = new Gee.ArrayList<Track> ();
      var listens = get_json_array_member(payload, "listens");
      if (listens == null) {
        return tracks;
      }

      listens.foreach_element((array, index, element) => {
        if (element.get_node_type() == Json.NodeType.OBJECT && tracks.size < limit) {
          var track = parse_listen(element.get_object());
          if (track != null) {
            tracks.add(track);
          }
        }
      });

      return tracks;
    }

    /**
     * Parses a single listen, or returns null if it has no track metadata
     */
    private Track? parse_listen(Json.Object listen) {
      var metadata = get_json_object_member(listen, "track_metadata");
      if (metadata == null) {
        return null;
      }

      var track = new Track();
      track.timestamp = get_json_int_member(listen, "listened_at");
      track.recording_msid = get_json_string_member(listen, "recording_msid");
      track.artist_name = get_json_string_member(metadata, "artist_name");
      track.track_name = get_json_string_member(metadata, "track_name");
      track.album_name = get_json_string_member(metadata, "release_name");

      var mapping = get_json_object_member(metadata, "mbid_mapping");
      if (mapping != null) {
        track.recording_mbid = get_json_string_member(mapping, "recording_mbid");
        track.release_group_mbid = get_json_string_member(mapping, "release_group_mbid");
        track.caa_release_mbid = get_json_string_member(mapping, "caa_release_mbid");
        track.caa_id = get_json_int_member(mapping, "caa_id");
      }

      return track;
    }

    /**
     * Helper method to safely get string members from JSON objects
     */
    private static string get_json_string_member(Json.Object obj, string member_name) {
      if (obj.has_member(member_name)) {
        var node = obj.get_member(member_name);
        if (node.get_node_type() == Json.NodeType.VALUE) {
          // Null for values of other types, e.g. numbers
          var value = node.get_string();
          if (value != null) {
            return value;
          }
        }
      }
      return "";
    }

    /**
     * Helper method to safely get integer members from JSON objects
     */
    private static int64 get_json_int_member(Json.Object obj, string member_name) {
      if (obj.has_member(member_name)) {
        var node = obj.get_member(member_name);
        if (node.get_node_type() == Json.NodeType.VALUE && node.get_value_type() == typeof (int64)) {
          return node.get_int();
        }
      }
      return 0;
    }

    /**
     * Helper method to safely get object members from JSON objects
     */
    private static Json.Object? get_json_object_member(Json.Object obj, string member_name) {
      if (obj.has_member(member_name)) {
        var node = obj.get_member(member_name);
        if (node.get_node_type() == Json.NodeType.OBJECT) {
          return node.get_object();
        }
      }
      return null;
    }

    /**
     * Helper method to safely get array members from JSON objects
     */
    private static Json.Array? get_json_array_member(Json.Object obj, string member_name) {
      if (obj.has_member(member_name)) {
        var node = obj.get_member(member_name);
        if (node.get_node_type() == Json.NodeType.ARRAY) {
          return node.get_array();
        }
      }
      return null;
    }

    /**
     * Downloads album art for a track with simple caching. Tracks without
     * art get the "missing" image.
     */
    public async Gdk.Pixbuf? get_album_art(Track track, int size) throws Error {
      var image_url = get_cover_url(track, size);
      var cache_key = @"$image_url:$size";

      if (image_cache.has_key(cache_key)) {
        return image_cache[cache_key];
      }

      Gdk.Pixbuf? pixbuf = null;

      if (image_url.length > 0) {
        var msg = new Soup.Message("GET", image_url);
        if (msg == null) {
          throw new IOError.INVALID_ARGUMENT("Invalid image URL: %s", image_url);
        }

        var response = yield session.send_and_read_async(msg, Priority.DEFAULT, cancellable);

        if (msg.status_code == 200) {
          var stream = new MemoryInputStream.from_bytes(response);

          // Decode on GIO's worker pool to keep the main loop free
          pixbuf = yield new Gdk.Pixbuf.from_stream_at_scale_async(stream, size, size, true, cancellable);
        } else if (msg.status_code != 404) {
          // 404 means the release (group) has no front cover; anything
          // else may be transient, so don't cache it
          throw new IOError.FAILED("Failed to download image: HTTP %u", msg.status_code);
        }
      }

      if (pixbuf == null) {
        pixbuf = new Gdk.Pixbuf.from_resource_at_scale(ListenBrainz.G_RESOURCE_PATH + "/icons/missing.png", size, size, true);
      }

      if (image_cache.size >= max_cache_size) {
        image_cache.clear();
      }

      image_cache[cache_key] = pixbuf;

      return pixbuf;
    }

    /**
     * Gets the Cover Art Archive URL of a track's front cover, or "" if it
     * has none. The archive serves 250 and 500 pixel thumbnails.
     */
    public string get_cover_url(Track track, int size) {
      var thumbnail = size <= 250 ? "250" : "500";

      // The exact image ListenBrainz shows for this listen
      if (track.caa_release_mbid.length > 0 && track.caa_id != 0) {
        return CAA_BASE + "release/" + track.caa_release_mbid + "/" + track.caa_id.to_string() + "-" + thumbnail + ".jpg";
      }

      // A release group's cover is picked from any of its releases
      if (track.release_group_mbid.length > 0) {
        return CAA_BASE + "release-group/" + track.release_group_mbid + "/front-" + thumbnail;
      }

      return "";
    }
  }
}
