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

// The GPUs the system's Vulkan loader reports, in its order, and their names if `names` is given; empty without Vulkan.
// Loads libvulkan at run time.
QList<GpuType> vulkanDevices(QStringList *names = nullptr);

struct GraphicsStart {
    QString choice;        // what the user picked in About: auto, vulkan or opengl
    bool vulkan = false;   // whether Shrew asked Qt for Vulkan
    bool vulkanAvailable = false;  // a real GPU with a Vulkan driver
    // Why the choice wasn't followed, for About: "" (it was), "noVulkan", "failed" (Vulkan failed to start this
    // version) or "environment" (SHREW_GRAPHICS or QSG_RHI_BACKEND decides).
    QString reason;
    QString device;        // the Vulkan GPU's name, when Vulkan was chosen
};

// Before the window exists: choose Vulkan or OpenGL. `choice` is the user's setting (auto, vulkan or opengl);
// `failedVersion` is the Shrew version that last failed to start with Vulkan, if any. SHREW_GRAPHICS=opengl or vulkan
// overrides, and QSG_RHI_BACKEND is left to Qt.
GraphicsStart chooseGraphics(const QString &choice, const QString &failedVersion);

}  // namespace shrew
