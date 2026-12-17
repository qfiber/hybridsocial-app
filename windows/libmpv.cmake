# media_kit_libs_windows_video brings a libmpv from September 2023. It decodes
# files from anyone's posts, so ship a current one instead: media_kit's own later
# build, with the same functions. To update, change the three values together
# from https://github.com/media-kit/libmpv-win32-video-cmake/releases
set(MPV_RELEASE "20261123")
set(MPV_ARCHIVE "mpv-dev-x86_64-20261123-git-b0841e8c4d.7z")
set(MPV_SHA256 "437191bc801cd6f9f87c24e79a7f4afd117d07f609d196184a031634bcc1dcd3")

set(MPV_DIR "${CMAKE_BINARY_DIR}/libmpv-${MPV_RELEASE}")
# Downloads only if the file isn't there yet; stops the build on another hash.
file(DOWNLOAD
  "https://github.com/media-kit/libmpv-win32-video-cmake/releases/download/${MPV_RELEASE}/${MPV_ARCHIVE}"
  "${CMAKE_BINARY_DIR}/${MPV_ARCHIVE}"
  EXPECTED_HASH SHA256=${MPV_SHA256})
file(ARCHIVE_EXTRACT INPUT "${CMAKE_BINARY_DIR}/${MPV_ARCHIVE}" DESTINATION "${MPV_DIR}" PATTERNS "libmpv-2.dll")

list(TRANSFORM PLUGIN_BUNDLED_LIBRARIES REPLACE "^.*/libmpv-2\\.dll$" "${MPV_DIR}/libmpv-2.dll")
list(FIND PLUGIN_BUNDLED_LIBRARIES "${MPV_DIR}/libmpv-2.dll" MPV_FOUND)
if(MPV_FOUND EQUAL -1 OR NOT EXISTS "${MPV_DIR}/libmpv-2.dll")
  message(FATAL_ERROR "The current libmpv did not replace the old one: has media_kit_libs_windows_video changed?")
endif()
