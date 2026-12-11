// Vulkan where a real GPU supports it, OpenGL everywhere else. Qt already carries both; nothing extra is installed.
#pragma once

#include <QList>
#include <QString>

namespace shrew {

// Vulkan's device types, as vkGetPhysicalDeviceProperties reports them.
enum class GpuType { Other = 0, Integrated = 1, Discrete = 2, Virtual = 3, Cpu = 4 };

// The device to draw on, or -1 for OpenGL: the integrated GPU first (it saves power and never wakes a laptop's
// discrete card), then a discrete one. A CPU device (lavapipe) would be slower than OpenGL; virtual GPUs are left to
// OpenGL too.
int pickVulkanDevice(const QList<GpuType> &devices);

// The GPUs the system's Vulkan loader reports, in its order; empty without Vulkan. Loads libvulkan at run time.
QList<GpuType> vulkanDevices();

// Before the window exists: choose Vulkan or OpenGL. `failedVersion` is the Shrew version that last failed to start
// with Vulkan, if any. SHREW_GRAPHICS=opengl or vulkan overrides, and QSG_RHI_BACKEND is left to Qt. Returns a short
// note on the choice, for the log.
QString chooseGraphics(const QString &failedVersion);

}  // namespace shrew
