//! Which GPU to draw on with Vulkan. Finding the GPUs stays in the window, which loads Vulkan at run time.

/// Vulkan's device types, as vkGetPhysicalDeviceProperties reports them.
pub const OTHER: u32 = 0;
pub const INTEGRATED: u32 = 1;
pub const DISCRETE: u32 = 2;
pub const VIRTUAL: u32 = 3;
pub const CPU: u32 = 4;

/// The device to draw on, or None for OpenGL: the integrated GPU first (it saves power and never wakes a laptop's
/// discrete card), then a discrete one. A CPU device (lavapipe) would be slower than OpenGL; virtual GPUs are left to
/// OpenGL too.
pub fn pick_vulkan_device(devices: &[u32]) -> Option<usize> {
    [INTEGRATED, DISCRETE].iter().find_map(|wanted| devices.iter().position(|device| device == wanted))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn integrated_first() {
        assert_eq!(pick_vulkan_device(&[]), None);
        assert_eq!(pick_vulkan_device(&[CPU]), None);
        assert_eq!(pick_vulkan_device(&[VIRTUAL, OTHER]), None);
        assert_eq!(pick_vulkan_device(&[DISCRETE]), Some(0));
        assert_eq!(pick_vulkan_device(&[DISCRETE, INTEGRATED]), Some(1));
        assert_eq!(pick_vulkan_device(&[CPU, DISCRETE]), Some(1));
    }
}
