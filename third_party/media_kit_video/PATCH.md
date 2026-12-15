# media_kit_video 2.0.1 (local fork)

This directory is a verbatim copy of [`media_kit_video` 2.0.1](https://pub.dev/packages/media_kit_video/versions/2.0.1)
(the `example/` directory was removed) plus Windows rendering fixes.

On Windows, paused opens may provide only `w/h` without `dw/dh`. The native
controller and texture widget use `windowsVideoSize` to accept a complete
coded pair until display dimensions arrive. Empty parameters still hide the
previous clip when a player is reused.

## Why

On Windows the plugin can kill the whole process while a video is being painted.
`VideoOutput` publishes its `texture_id_` **before** the descriptor that id refers to is
inserted into `textures_` / `pixel_buffer_textures_`, and `~VideoOutput()` clears those maps
**before** it clears `texture_id_`. The raster thread may therefore run the external-texture
populate callback in that window, see a non-zero id that is missing from the map, and
`unordered_map::at()` throws `std::out_of_range`. Nothing catches it, so the process dies in
`abort()` → `__fastfail` (`0xC0000409`, BEX64 "STACK_BUFFER_OVERRUN").

In IRIS this is easy to hit: short video mode keeps three `Player`/`VideoController` pairs
alive and re-creates textures whenever a video with a different resolution is opened or a
pool slot is disposed. A crash dump from a real install showed exactly this:

```
media_kit_video_plugin.dll  std::_Xout_of_range("invalid unordered_map<K, T> key")
  ← flutter::ExternalTextureD3d::PopulateTexture
  ← flutter::FlutterWindowsTextureRegistrar::PopulateTexture
  ← flutter::EmbedderExternalTextureGL::ResolveTextureImpeller
  ← flutter::TextureLayer::Paint   (raster thread)
  ← std::terminate ← abort ← int 29h        (0xC0000409, fastfail code 7)
```

Upstream report (still open, no release with a fix): <https://github.com/media-kit/media-kit/issues/1484>.
`media_kit_video` 2.0.1 is the newest published version, so there is nothing to upgrade to.

## Windows video output changes

1. `Resize()` — takes the old id under `textures_mutex_` and clears `texture_id_` **before**
   unregistering/rebuilding the surface, and publishes the new id only after the new
   descriptor is in the maps.
2. `~VideoOutput()` — clears `texture_id_` under the lock before the unregister callback
   empties the maps.
3. `Render()`, `CheckAndResize()` and both texture populate callbacks — `find()` instead of
   `at()`, so a missing descriptor returns `nullptr` (one unpainted frame) instead of
   throwing.
4. Same treatment for the S/W (pixel buffer) path, which had the identical `.at()` pattern.

5. Software rendering releases a failed ANGLE backend before fallback, supplies
   the native `size_t` stride and scales both dimensions into 1920×1080 without
   truncating portraits to zero. Empty mpv output parameters start initialized.

6. `SetSize()` applies the requested size on the render thread it already runs
   on (`CheckAndResize()` + `Render()`, both paths), instead of only storing it
   for the next mpv frame callback. A paused preload never produces that
   callback, so the texture used to be rebuilt when playback started — i.e. after
   the page became visible, which is one black frame / a visible hitch per
   switch. The replaceable path is guarded by `destroyed_` and a non-null
   `render_context_`.

7. `VideoOutputManager` queues create, resize and dispose requests in arrival
   order on one worker. This worker is separate from the render thread, since
   creation and disposal wait for work on that thread. The plugin drains the
   manager before destroying its main-thread callback queue.
8. `VideoOutput` stops mpv updates and drains resizes before retiring its last
   texture. Each raster callback checks its own descriptor. Disposal waits for
   all registered descriptors, including old ones still being retired, then
   releases mpv while its GL context is current. An empty registry needs no
   callback. The Windows controller reports initialization failure for id -1.
9. The initial 1x1 Windows texture completes controller setup only. The first
   frame signal waits for video dimensions. If registration fails during a
   resize, the next update retries even when the surface size already matches.

The public API is unchanged. IRIS also checks the current media dimensions
against the reported texture, including the software fallback size. A match
is not a GPU presentation acknowledgment, especially for same-size clips.

## Removing the fork

Do that once a `media_kit_video` release includes a fix for #1484 (check its changelog for
`out_of_range` / texture callback changes). Before deleting this directory:

1. Move the Dart-side Windows size / first-frame helpers imported directly from this fork
   (`package:media_kit_video/windows_video_size.dart`, first-frame threshold behavior in
   `video_controller.dart` / `video_texture.dart`) back into `lib/` or confirm the upstream
   release exposes equivalent APIs; update `lib/hooks/player/use_media_kit_player.dart`,
   `lib/utils/wait_for_first_frame.dart`, and `test/wait_for_first_frame_test.dart`.
2. Delete this directory, drop the `dependency_overrides` entry in the root `pubspec.yaml`,
   regenerate `pubspec.lock`, and remove `third_party/**` from `analysis_options.yaml`.
3. Re-run `flutter test` and the Windows native checks listed in `docs/TESTING.md`; the
   fork also carries the first-frame 1×1 placeholder and resize-registration fixes that
   must be re-verified against the new upstream release.
