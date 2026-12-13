// This file is a part of media_kit
// (https://github.com/media-kit/media-kit).
//
// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
// All rights reserved.
// Use of this source code is governed by MIT license that can be found in the
// LICENSE file.

#include "video_output.h"

#include <algorithm>

// [iris patch] Local fork of media_kit_video 2.0.1.
//
// The stock file publishes |texture_id_| *before* the descriptor it refers to
// is inserted into |textures_| / |pixel_buffer_textures_| (and clears those
// maps in ~VideoOutput while |texture_id_| is still non-zero). The raster
// thread may therefore run the texture populate callback in between, see a
// non-zero id that is missing from the map, and throw
// std::out_of_range from unordered_map::at(). Nothing catches it, so the
// process dies via __fastfail (0xC0000409 / BEX64).
//
// Upstream report: https://github.com/media-kit/media-kit/issues/1484
// The id is only published after the map holds it, cleared
// before anything the id refers to goes away, and every lookup uses find().
// See third_party/media_kit_video/PATCH.md.

// Limit the frame size to 1080p in software rendering.
// This is for performance reasons & to avoid allocating too much memory.
#define SW_RENDERING_MAX_WIDTH 1920
#define SW_RENDERING_MAX_HEIGHT 1080
#define SW_RENDERING_PIXEL_BUFFER_SIZE \
  (SW_RENDERING_MAX_WIDTH) * (SW_RENDERING_MAX_HEIGHT) * (4)

// [iris patch] Fit both axes together. Dividing first truncated portrait
// widths to zero, leaving Flutter on the initial 1x1 texture.
static void FitSoftwareFrame(int64_t& width, int64_t& height) {
  if (width <= 0 || height <= 0) return;
  if (width > SW_RENDERING_MAX_WIDTH) {
    height = (std::max<int64_t>)(1, height * SW_RENDERING_MAX_WIDTH / width);
    width = SW_RENDERING_MAX_WIDTH;
  }
  if (height > SW_RENDERING_MAX_HEIGHT) {
    width = (std::max<int64_t>)(1, width * SW_RENDERING_MAX_HEIGHT / height);
    height = SW_RENDERING_MAX_HEIGHT;
  }
}

VideoOutput::VideoOutput(int64_t handle,
                         VideoOutputConfiguration configuration,
                         flutter::PluginRegistrarWindows* registrar,
                         ThreadPool* thread_pool_ref)
    : handle_(reinterpret_cast<mpv_handle*>(handle)),
      width_(configuration.width),
      height_(configuration.height),
      configuration_(configuration),
      registrar_(registrar),
      thread_pool_ref_(thread_pool_ref) {
  // The constructor must be invoked through the thread pool, because
  // |ANGLESurfaceManager| & libmpv render context creation can conflict with
  // the existing |Render| or |Resize| calls from another |VideoOutput|
  // instances (which will result in access violation).
  auto future = thread_pool_ref_->Post([&]() {
    mpv_set_option_string(handle_, "video-sync", "audio");
    mpv_set_option_string(handle_, "video-timing-offset", "0");
    // First try to initialize video playback with hardware acceleration &
    // |ANGLESurfaceManager|, use S/W API as fallback.
    auto is_hardware_acceleration_enabled = false;
    // Attempt to use H/W rendering.
    if (configuration.enable_hardware_acceleration) {
      try {
        // OpenGL context needs to be set before |mpv_render_context_create|.
        surface_manager_ = std::make_unique<ANGLESurfaceManager>(
            static_cast<int32_t>(width_.value_or(1)),
            static_cast<int32_t>(height_.value_or(1)));
        surface_manager_->MakeCurrent(true);
        Resize(width_.value_or(1), height_.value_or(1));
        mpv_opengl_init_params gl_init_params{
            [](auto, auto name) {
              return reinterpret_cast<void*>(eglGetProcAddress(name));
            },
            nullptr,
        };
        mpv_render_param params[] = {
            {MPV_RENDER_PARAM_API_TYPE, MPV_RENDER_API_TYPE_OPENGL},
            {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &gl_init_params},
            {MPV_RENDER_PARAM_INVALID, nullptr},
        };
        // Create render context.
        if (mpv_render_context_create(&render_context_, handle_, params) == 0) {
          mpv_render_context_set_update_callback(
              render_context_,
              [](void* context) {
                // Notify Flutter that a new frame is available. The actual
                // rendering will take place in the |Render| method, which will
                // be called by Flutter on the render thread.
                auto that = reinterpret_cast<VideoOutput*>(context);
                that->NotifyRender();
              },
              reinterpret_cast<void*>(this));
          // Set flag to true, indicating that H/W rendering is supported.
          is_hardware_acceleration_enabled = true;
          std::cout << "media_kit: VideoOutput: Using H/W rendering."
                    << std::endl;
        }
      } catch (...) {
        // Do nothing.
        // Likely received an |std::runtime_error| from |ANGLESurfaceManager|,
        // which indicates that H/W rendering is not supported.
      }
    }
    if (!is_hardware_acceleration_enabled) {
      // [iris patch] GL context creation can fail after ANGLE was created.
      if (surface_manager_) {
        surface_manager_->MakeCurrent(false);
        surface_manager_.reset();
      }
      std::cout << "media_kit: VideoOutput: Using S/W rendering." << std::endl;
      // Allocate a "large enough" buffer ahead of time.
      pixel_buffer_ =
          std::make_unique<uint8_t[]>(SW_RENDERING_PIXEL_BUFFER_SIZE);
      Resize(width_.value_or(1), height_.value_or(1));
      mpv_render_param params[] = {
          {MPV_RENDER_PARAM_API_TYPE, MPV_RENDER_API_TYPE_SW},
          {MPV_RENDER_PARAM_INVALID, nullptr},
      };
      if (mpv_render_context_create(&render_context_, handle_, params) == 0) {
        mpv_render_context_set_update_callback(
            render_context_,
            [](void* context) {
              // Notify Flutter that a new frame is available. The actual
              // rendering will take place in the |Render| method, which will be
              // called by Flutter on the render thread.
              auto that = reinterpret_cast<VideoOutput*>(context);
              that->NotifyRender();
            },
            reinterpret_cast<void*>(this));
      }
    }
  });
  future.wait();
}

VideoOutput::~VideoOutput() {
  destroyed_ = true;
  // [iris patch] Unpublish the texture id before the maps are cleared below.
  // Previously |texture_id_| stayed non-zero until after the maps had been
  // emptied, so a raster-thread populate could still pass the `if
  // (texture_id_)` check and throw from unordered_map::at().
  int64_t texture_id = 0;
  {
    std::lock_guard<std::mutex> lock(textures_mutex_);
    texture_id = texture_id_;
    texture_id_ = 0;
  }
  auto promise = std::promise<void>();
  if (texture_id) {
    registrar_->texture_registrar()->UnregisterTexture(
        texture_id, [&, texture_id]() {
          // Add one more task into the thread pool queue & exit the destructor
          // only when it gets executed. This will ensure that all the tasks
          // posted to the thread pool i.e. render or resize before this are
          // executed (and won't reference the dead object anymore), most
          // notably |CheckAndResize| & |Render|.
          auto future = thread_pool_ref_->Post([&, id = texture_id]() {
            std::cout << "media_kit: VideoOutput: Free Texture: " << id
                      << std::endl;
            std::cout << "VideoOutput::~VideoOutput: "
                      << reinterpret_cast<int64_t>(handle_) << std::endl;
            std::lock_guard<std::mutex> lock(textures_mutex_);
            texture_variants_.clear();
            // H/W
            textures_.clear();
            // S/W
            pixel_buffer_textures_.clear();
            // Free (call destructor) |ANGLESurfaceManager| through the thread
            // pool. This will ensure synchronized EGL or ANGLE usage & won't
            // conflict with |Render| or |CheckAndResize| of other
            // |VideoOutput|s.
            surface_manager_.reset(nullptr);
            promise.set_value();
          });
        });
  }

  promise.get_future().wait();

  thread_pool_ref_->Post([render_context = render_context_]() {
    mpv_render_context_free(render_context);
  });
}

void VideoOutput::NotifyRender() {
  if (destroyed_) {
    return;
  }
  thread_pool_ref_->Post(std::bind(&VideoOutput::CheckAndResize, this));
  thread_pool_ref_->Post(std::bind(&VideoOutput::Render, this));
}

void VideoOutput::Render() {
  // [iris patch] Take the id once, under the lock, and never dereference a
  // descriptor that may have been erased concurrently (see PATCH.md).
  int64_t texture_id = 0;
  {
    std::lock_guard<std::mutex> lock(textures_mutex_);
    texture_id = texture_id_;
  }
  if (texture_id) {
    // H/W
    if (surface_manager_ != nullptr) {
      surface_manager_->Draw([&]() {
        mpv_opengl_fbo fbo{
            0,
            surface_manager_->width(),
            surface_manager_->height(),
            0,
        };
        mpv_render_param params[]{
            {MPV_RENDER_PARAM_OPENGL_FBO, &fbo},
            {MPV_RENDER_PARAM_INVALID, nullptr},
        };
        mpv_render_context_render(render_context_, params);
      });
    }
    // S/W
    if (pixel_buffer_ != nullptr) {
      FlutterDesktopPixelBuffer* pixel_buffer_texture = nullptr;
      {
        std::lock_guard<std::mutex> lock(textures_mutex_);
        auto it = pixel_buffer_textures_.find(texture_id);
        if (it != pixel_buffer_textures_.end()) {
          pixel_buffer_texture = it->second.get();
        }
      }
      if (pixel_buffer_texture == nullptr) {
        return;
      }
      int32_t size[]{
          static_cast<int32_t>(pixel_buffer_texture->width),
          static_cast<int32_t>(pixel_buffer_texture->height),
      };
      // [iris patch] MPV_RENDER_PARAM_SW_STRIDE takes a size_t pointer.
      size_t pitch = 4 * static_cast<size_t>(size[0]);
      mpv_render_param params[]{
          {MPV_RENDER_PARAM_SW_SIZE, size},
          {MPV_RENDER_PARAM_SW_FORMAT, "rgb0"},
          {MPV_RENDER_PARAM_SW_STRIDE, &pitch},
          {MPV_RENDER_PARAM_SW_POINTER, pixel_buffer_.get()},
          {MPV_RENDER_PARAM_INVALID, nullptr},
      };
      mpv_render_context_render(render_context_, params);
    }
    try {
      // Notify Flutter that a new frame is available.
      registrar_->texture_registrar()->MarkTextureFrameAvailable(texture_id);
    } catch (...) {
      // Prevent any redundant exceptions if the texture is unregistered etc.
    }
  }
}

void VideoOutput::SetTextureUpdateCallback(
    std::function<void(int64_t, int64_t, int64_t)> callback) {
  texture_update_callback_ = callback;
  texture_update_callback_(texture_id_, GetVideoWidth(), GetVideoHeight());
}

void VideoOutput::SetSize(std::optional<int64_t> width,
                          std::optional<int64_t> height) {
  thread_pool_ref_->Post([&, width, height]() {
    if (destroyed_) {
      return;
    }
    // [iris patch] |CheckAndResize| & |Render| are otherwise queued only from
    // the mpv update callback, i.e. when a new frame appears. A paused
    // (preloaded) player never produces one, so a size reported before playback
    // was applied only after the user had already reached the page: the shared
    // single-threaded render pool then rebuilt the texture (and registered a new
    // texture id) while the picture was visible, which shows up as one black
    // frame / a visible hitch on every switch between different sizes.
    // |SetSize| already runs on that same render thread, so apply the requested
    // size right here. See PATCH.md.
    auto apply_size_change = [this]() {
      if (destroyed_ || render_context_ == nullptr) {
        return;
      }
      CheckAndResize();
      Render();
    };
    if (pixel_buffer_ && width && height && *width > 0 && *height > 0) {
      auto w = *width, h = *height;
      FitSoftwareFrame(w, h);
      width_ = w;
      height_ = h;
      apply_size_change();
      return;
    }
    if (width.has_value()) {
      // H/W
      if (surface_manager_ != nullptr) {
        width_ = width.value();
      }
      // S/W
      if (pixel_buffer_ != nullptr) {
        // Limit width if software rendering is being used.
        width_ = std::clamp(width.value(), static_cast<int64_t>(0),
                            static_cast<int64_t>(SW_RENDERING_MAX_WIDTH));
      }
    } else {
      width_ = std::nullopt;
    }
    if (height.has_value()) {
      // H/W
      if (surface_manager_ != nullptr) {
        height_ = height.value();
      }
      // S/W
      if (pixel_buffer_ != nullptr) {
        // Limit width if software rendering is being used.
        height_ = std::clamp(height.value(), static_cast<int64_t>(0),
                             static_cast<int64_t>(SW_RENDERING_MAX_HEIGHT));
      }
    } else {
      height_ = std::nullopt;
    }
    apply_size_change();
  });
}

void VideoOutput::CheckAndResize() {
  // Check if a new texture with different dimensions is needed.
  auto required_width = GetVideoWidth(), required_height = GetVideoHeight();
  if (required_width < 1 || required_height < 1) {
    // Invalid.
    return;
  }
  int64_t current_width = -1, current_height = -1;
  if (surface_manager_ != nullptr) {
    current_width = surface_manager_->width();
    current_height = surface_manager_->height();
  }
  if (pixel_buffer_ != nullptr) {
    // [iris patch] find() instead of at(): the descriptor may be gone.
    std::lock_guard<std::mutex> lock(textures_mutex_);
    auto it = pixel_buffer_textures_.find(texture_id_);
    if (it == pixel_buffer_textures_.end()) {
      return;
    }
    current_width = it->second->width;
    current_height = it->second->height;
  }
  // Currently rendered video output dimensions.
  // Either H/W or S/W rendered.
  assert(current_width > 0);
  assert(current_height > 0);
  if (required_width == current_width && required_height == current_height) {
    // No creation of new texture required.
    return;
  }
  Resize(required_width, required_height);
}

void VideoOutput::Resize(int64_t required_width, int64_t required_height) {
  std::cout << required_width << " " << required_height << std::endl;
  // [iris patch] Unpublish the current texture id before anything it refers to
  // is touched, and publish the replacement only once its descriptor is in the
  // map. The id and both maps are guarded by |textures_mutex_|, so the raster
  // thread can never observe a non-zero id that is missing from the maps.
  // Upstream: media-kit/media-kit#1484. See PATCH.md.
  int64_t previous_texture_id = 0;
  {
    std::lock_guard<std::mutex> lock(textures_mutex_);
    previous_texture_id = texture_id_;
    texture_id_ = 0;
  }
  // Unregister previously registered texture & delete underlying objects.
  if (previous_texture_id) {
    registrar_->texture_registrar()->UnregisterTexture(
        previous_texture_id, [&, id = previous_texture_id]() {
          if (id) {
            std::cout << "media_kit: VideoOutput: Free Texture: " << id
                      << std::endl;
            std::lock_guard<std::mutex> lock(textures_mutex_);
            if (destroyed_) {
              return;
            }
            if (texture_variants_.find(id) != texture_variants_.end()) {
              texture_variants_.erase(id);
            }
            // H/W
            if (textures_.find(id) != textures_.end()) {
              textures_.erase(id);
            }
            // S/W
            if (pixel_buffer_textures_.find(id) !=
                pixel_buffer_textures_.end()) {
              pixel_buffer_textures_.erase(id);
            }
          }
        });
  }
  // H/W
  if (surface_manager_ != nullptr) {
    // Destroy internal ID3D11Texture2D & EGLSurface & create new with updated
    // dimensions while preserving previous EGLDisplay & EGLContext.
    surface_manager_->SetSize(static_cast<int32_t>(required_width),
                              static_cast<int32_t>(required_height));
    auto texture = std::make_unique<FlutterDesktopGpuSurfaceDescriptor>();
    texture->struct_size = sizeof(FlutterDesktopGpuSurfaceDescriptor);
    texture->handle = surface_manager_->handle();
    texture->width = texture->visible_width = surface_manager_->width();
    texture->height = texture->visible_height = surface_manager_->height();
    texture->release_context = nullptr;
    texture->release_callback = [](void*) {};
    texture->format = kFlutterDesktopPixelFormatBGRA8888;
    auto texture_variant =
        std::make_unique<flutter::TextureVariant>(flutter::GpuSurfaceTexture(
            kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle, [&](auto, auto) {
              std::lock_guard<std::mutex> lock(textures_mutex_);
              const auto it = textures_.find(texture_id_);
              if (texture_id_ && it != textures_.end()) {
                surface_manager_->Read();
                return it->second.get();
              }
              return (FlutterDesktopGpuSurfaceDescriptor*)nullptr;
            }));
    // Register new texture.
    const int64_t new_texture_id =
        registrar_->texture_registrar()->RegisterTexture(texture_variant.get());
    std::cout << "media_kit: VideoOutput: Create Texture: " << new_texture_id
              << std::endl;
    int64_t published_texture_id = 0;
    {
      std::lock_guard<std::mutex> lock(textures_mutex_);
      textures_.emplace(std::make_pair(new_texture_id, std::move(texture)));
      texture_variants_.emplace(
          std::make_pair(new_texture_id, std::move(texture_variant)));
      // Publish only now that the descriptor is reachable.
      texture_id_ = new_texture_id;
      published_texture_id = texture_id_;
    }
    // Notify public texture update callback.
    texture_update_callback_(published_texture_id, required_width,
                             required_height);
  }
  // S/W
  if (pixel_buffer_ != nullptr) {
    auto pixel_buffer_texture = std::make_unique<FlutterDesktopPixelBuffer>();
    pixel_buffer_texture->buffer = pixel_buffer_.get();
    pixel_buffer_texture->width = required_width;
    pixel_buffer_texture->height = required_height;
    pixel_buffer_texture->release_context = nullptr;
    pixel_buffer_texture->release_callback = [](void*) {};
    auto texture_variant = std::make_unique<flutter::TextureVariant>(
        flutter::PixelBufferTexture([&](auto, auto) {
          std::lock_guard<std::mutex> lock(textures_mutex_);
          const auto it = pixel_buffer_textures_.find(texture_id_);
          if (texture_id_ && it != pixel_buffer_textures_.end()) {
            return it->second.get();
          }
          return (FlutterDesktopPixelBuffer*)nullptr;
        }));
    // Register new texture.
    const int64_t new_texture_id =
        registrar_->texture_registrar()->RegisterTexture(texture_variant.get());
    std::cout << "media_kit: VideoOutput: Create Texture: " << new_texture_id
              << std::endl;
    int64_t published_texture_id = 0;
    {
      std::lock_guard<std::mutex> lock(textures_mutex_);
      pixel_buffer_textures_.emplace(
          std::make_pair(new_texture_id, std::move(pixel_buffer_texture)));
      texture_variants_.emplace(
          std::make_pair(new_texture_id, std::move(texture_variant)));
      // Publish only now that the descriptor is reachable.
      texture_id_ = new_texture_id;
      published_texture_id = texture_id_;
    }
    // Notify public texture update callback.
    texture_update_callback_(published_texture_id, required_width,
                             required_height);
  }
}

int64_t VideoOutput::GetVideoWidth() {
  // Fixed width.
  if (width_) {
    return width_.value();
  }
  // Video resolution dependent width.
  int64_t width = 0;
  int64_t height = 0;

  mpv_node params{};
  mpv_get_property(handle_, "video-out-params", MPV_FORMAT_NODE, &params);

  int64_t dw = 0, dh = 0, rotate = 0;
  if (params.format == MPV_FORMAT_NODE_MAP) {
    for (int32_t i = 0; i < params.u.list->num; i++) {
      char* key = params.u.list->keys[i];
      auto value = params.u.list->values[i];
      if (value.format == MPV_FORMAT_INT64) {
        if (strcmp(key, "dw") == 0) {
          dw = value.u.int64;
        }
        if (strcmp(key, "dh") == 0) {
          dh = value.u.int64;
        }
        if (strcmp(key, "rotate") == 0) {
          rotate = value.u.int64;
        }
      }
    }
    mpv_free_node_contents(&params);
  }

  width = rotate == 0 || rotate == 180 ? dw : dh;
  height = rotate == 0 || rotate == 180 ? dh : dw;

  if (pixel_buffer_) FitSoftwareFrame(width, height);

  return width;
}

int64_t VideoOutput::GetVideoHeight() {
  // Fixed height.
  if (height_) {
    return height_.value();
  }
  // Video resolution dependent height.
  int64_t width = 0;
  int64_t height = 0;

  mpv_node params{};
  mpv_get_property(handle_, "video-out-params", MPV_FORMAT_NODE, &params);

  int64_t dw = 0, dh = 0, rotate = 0;
  if (params.format == MPV_FORMAT_NODE_MAP) {
    for (int32_t i = 0; i < params.u.list->num; i++) {
      char* key = params.u.list->keys[i];
      auto value = params.u.list->values[i];
      if (value.format == MPV_FORMAT_INT64) {
        if (strcmp(key, "dw") == 0) {
          dw = value.u.int64;
        }
        if (strcmp(key, "dh") == 0) {
          dh = value.u.int64;
        }
        if (strcmp(key, "rotate") == 0) {
          rotate = value.u.int64;
        }
      }
    }
    mpv_free_node_contents(&params);
  }

  width = rotate == 0 || rotate == 180 ? dw : dh;
  height = rotate == 0 || rotate == 180 ? dh : dw;

  if (pixel_buffer_) FitSoftwareFrame(width, height);

  return height;
}
