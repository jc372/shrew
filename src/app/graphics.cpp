#include "graphics.h"

#include <QQuickWindow>
#include <QSGRendererInterface>
#include <cstdint>
#include <cstring>
#include <vector>

#ifdef __linux__
#include <dlfcn.h>
#endif

namespace shrew {

int pickVulkanDevice(const QList<GpuType> &devices)
{
    for (const GpuType wanted : {GpuType::Integrated, GpuType::Discrete}) {
        const qsizetype index = devices.indexOf(wanted);
        if (index >= 0)
            return int(index);
    }
    return -1;
}

#ifdef __linux__
namespace {

// The few pieces of Vulkan's C interface the check needs, so building Shrew needs no Vulkan headers. This ABI is
// frozen by the Vulkan specification.
struct ApplicationInfo {
    uint32_t sType = 0;  // VK_STRUCTURE_TYPE_APPLICATION_INFO
    const void *next = nullptr;
    const char *name = "Shrew";
    uint32_t version = 0;
    const char *engine = nullptr;
    uint32_t engineVersion = 0;
    uint32_t apiVersion = (1u << 22);  // 1.0
};
struct InstanceCreateInfo {
    uint32_t sType = 1;  // VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO
    const void *next = nullptr;
    uint32_t flags = 0;
    const ApplicationInfo *application = nullptr;
    uint32_t layerCount = 0;
    const char *const *layers = nullptr;
    uint32_t extensionCount = 0;
    const char *const *extensions = nullptr;
};
using Instance = void *;
using PhysicalDevice = void *;
using Function = void (*)();
using GetInstanceProcAddr = Function (*)(Instance, const char *);
using CreateInstance = int32_t (*)(const InstanceCreateInfo *, const void *, Instance *);
using DestroyInstance = void (*)(Instance, const void *);
using EnumeratePhysicalDevices = int32_t (*)(Instance, uint32_t *, PhysicalDevice *);
using GetPhysicalDeviceProperties = void (*)(PhysicalDevice, void *);

}  // namespace

QList<GpuType> vulkanDevices(QStringList *names)
{
    QList<GpuType> devices;
    void *library = dlopen("libvulkan.so.1", RTLD_NOW | RTLD_LOCAL);
    if (!library)
        return devices;
    const auto lookup = reinterpret_cast<GetInstanceProcAddr>(dlsym(library, "vkGetInstanceProcAddr"));
    const auto create = lookup ? reinterpret_cast<CreateInstance>(lookup(nullptr, "vkCreateInstance")) : nullptr;
    ApplicationInfo application;
    InstanceCreateInfo info;
    info.application = &application;
    Instance instance = nullptr;
    if (create && create(&info, nullptr, &instance) == 0 && instance) {
        const auto enumerate = reinterpret_cast<EnumeratePhysicalDevices>(lookup(instance, "vkEnumeratePhysicalDevices"));
        const auto properties = reinterpret_cast<GetPhysicalDeviceProperties>(lookup(instance, "vkGetPhysicalDeviceProperties"));
        uint32_t count = 0;
        if (enumerate && properties && enumerate(instance, &count, nullptr) == 0 && count > 0) {
            std::vector<PhysicalDevice> found(count);
            if (enumerate(instance, &count, found.data()) >= 0) {
                for (uint32_t index = 0; index < count; ++index) {
                    // VkPhysicalDeviceProperties is under 1 KiB; deviceType is its fifth 32-bit field.
                    alignas(8) unsigned char buffer[4096] = {};
                    properties(found[index], buffer);
                    uint32_t type = 0;
                    std::memcpy(&type, buffer + 16, sizeof type);
                    devices.append(type <= 4 ? GpuType(type) : GpuType::Other);
                    if (names)  // deviceName: char[256] after apiVersion, driverVersion, vendorID, deviceID, deviceType
                        names->append(QString::fromUtf8(reinterpret_cast<const char *>(buffer + 20), qstrnlen(reinterpret_cast<const char *>(buffer + 20), 256)));
                }
            }
        }
        if (const auto destroy = reinterpret_cast<DestroyInstance>(lookup(instance, "vkDestroyInstance")))
            destroy(instance, nullptr);
    }
    dlclose(library);
    return devices;
}
#else
QList<GpuType> vulkanDevices(QStringList *)
{
    return {};
}
#endif

GraphicsStart chooseGraphics(const QString &choice, const QString &failedVersion)
{
    GraphicsStart start;
    start.choice = choice == QLatin1String("vulkan") || choice == QLatin1String("opengl") ? choice : QStringLiteral("auto");
#ifdef __linux__
    QStringList names;
    const QList<GpuType> devices = vulkanDevices(&names);
    const int device = pickVulkanDevice(devices);
    start.vulkanAvailable = device >= 0;
    if (qEnvironmentVariableIsSet("QSG_RHI_BACKEND")) {
        start.reason = QStringLiteral("environment");
        return start;
    }
    QString wanted = start.choice;
    const QString forced = qEnvironmentVariable("SHREW_GRAPHICS");
    if (forced == QLatin1String("opengl") || forced == QLatin1String("vulkan")) {
        wanted = forced;
        if (forced != start.choice)
            start.reason = QStringLiteral("environment");
    }
    if (wanted == QLatin1String("opengl"))
        return start;
    // A forced Vulkan is tried even after a failure; the window falls back again if it fails.
    if (failedVersion == QLatin1String(SHREW_VERSION) && forced != QLatin1String("vulkan")) {
        start.reason = QStringLiteral("failed");
        return start;
    }
    if (device < 0 && forced != QLatin1String("vulkan")) {
        if (wanted == QLatin1String("vulkan"))
            start.reason = QStringLiteral("noVulkan");
        return start;
    }
    if (device >= 0) {
        qputenv("QT_VK_PHYSICAL_DEVICE_INDEX", QByteArray::number(device));
        start.device = names.value(device);
    }
    QQuickWindow::setGraphicsApi(QSGRendererInterface::Vulkan);
    start.vulkan = true;
#else
    Q_UNUSED(failedVersion);
#endif
    return start;
}

}  // namespace shrew
