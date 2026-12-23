/// A standalone host can load the existing TrackX package's bundled resources.
abstract final class TrackXAssets {
  static bool packageHost = false;

  static String key(String path) =>
      packageHost ? 'packages/trackx/$path' : path;
}
