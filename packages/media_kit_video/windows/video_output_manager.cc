// This file is a part of media_kit
// (https://github.com/media-kit/media-kit).
//
// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
// All rights reserved.
// Use of this source code is governed by MIT license that can be found in the
// LICENSE file.

#include "video_output_manager.h"

VideoOutputManager::VideoOutputManager(
    flutter::PluginRegistrarWindows* registrar)
    : registrar_(registrar) {}

void VideoOutputManager::Create(
    int64_t handle,
    VideoOutputConfiguration configuration,
    std::function<void(int64_t, int64_t, int64_t)> texture_update_callback) {
  std::thread([=]() {
    std::lock_guard<std::mutex> lock(mutex_);
    if (video_outputs_.find(handle) == video_outputs_.end()) {
      auto instance = std::make_unique<VideoOutput>(
          handle, configuration, registrar_, thread_pool_.get());
      instance->SetTextureUpdateCallback(texture_update_callback);
      video_outputs_.insert(std::make_pair(handle, std::move(instance)));
    }
  }).detach();
}

void VideoOutputManager::SetSize(int64_t handle,
                                 std::optional<int64_t> width,
                                 std::optional<int64_t> height) {
  std::thread([=]() {
    std::lock_guard<std::mutex> lock(mutex_);
    if (video_outputs_.find(handle) != video_outputs_.end()) {
      video_outputs_[handle]->SetSize(width, height);
    }
  }).detach();
}

void VideoOutputManager::Dispose(int64_t handle) {
  std::thread([=]() {
    std::unique_ptr<VideoOutput> to_destroy;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      auto it = video_outputs_.find(handle);
      if (it != video_outputs_.end()) {
        to_destroy = std::move(it->second);
        video_outputs_.erase(it);
      }
    }
    to_destroy.reset();
  }).detach();
}

VideoOutputManager::~VideoOutputManager() {
  std::unordered_map<int64_t, std::unique_ptr<VideoOutput>> to_destroy;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    to_destroy.swap(video_outputs_);
  }
  // |VideoOutput| destructor will do the relevant cleanup outside |mutex_|.
  to_destroy.clear();
}
