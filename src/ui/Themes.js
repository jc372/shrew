.pragma library

// Each theme is a small world: palette, display font, chart style, shapes, scene and shrew outfit.
// Text colours must reach 4.5:1 on `surface` and `window`, and series colours 3:1 (tests/themes.py).
// Series roles: accent = CPU, blue = memory and disk, violet = GPU and writes, mint = network, amber = power and heat.
// `font` empty means the desktop font. `numberScale` evens out fonts that run small or wide.
const themes = [
    {key: "burrow", name: "Burrow", blurb: "Glowing mushrooms, deep underground", dark: true,
        window: "#1b1410", surface: "#2b2019", ink: "#fbeedb",
        accent: "#ff9d5c", mint: "#55d6a4", blue: "#7fb8ff", amber: "#ffd166", violet: "#f07fba",
        font: "Fredoka", weight: 600, numberScale: 1.05, chart: "soft", radius: 18, line: 1, shadow: 0,
        scene: "burrow", outfit: "headlamp", fur: "#a9795a", belly: "#e8c7a4"},
    {key: "nightdrive", name: "Night Drive", blurb: "The busier your PC, the faster the road", dark: true,
        window: "#120b2e", surface: "#1e1547", ink: "#f6efff",
        accent: "#ff6fb0", mint: "#2fe0c2", blue: "#3f9bff", amber: "#ffb84d", violet: "#f5a3ff",
        font: "Audiowide", weight: 400, numberScale: 0.86, chart: "neon", radius: 10, line: 1, shadow: 0,
        scene: "nightdrive", outfit: "shades", fur: "#8f7ad6", belly: "#e2c9ff"},
    {key: "arcade", name: "Arcade", blurb: "Chunky pixels and block charts", dark: true,
        window: "#0b0d1a", surface: "#171b33", ink: "#ffffff",
        accent: "#ffd91f", mint: "#3ddc6b", blue: "#45b0ff", amber: "#ff9436", violet: "#ff6fcf",
        font: "Press Start 2P", weight: 400, numberScale: 0.66, headingScale: 0.7, numberGap: 5, chart: "blocks", radius: 0, line: 2, shadow: 4,
        scene: "arcade", outfit: "crown", fur: "#d98b4a", belly: "#ffe0b0", pixel: true},
    {key: "reef", name: "Reef", blurb: "Bubbles rise when the CPU works", dark: true,
        window: "#04263a", surface: "#083850", ink: "#eafaff",
        accent: "#ff9b80", mint: "#5fe3b2", blue: "#4aa8ff", amber: "#ffd86b", violet: "#ffa8d8",
        font: "Fredoka", weight: 600, numberScale: 1.05, chart: "soft", radius: 22, line: 1, shadow: 0,
        scene: "reef", outfit: "snorkel", fur: "#8296a8", belly: "#dcebf2"},
    {key: "comic", name: "Comic", blurb: "Thick ink, loud colors, cape included", dark: false,
        window: "#ffd93b", surface: "#ffffff", ink: "#15131a",
        accent: "#d4162c", mint: "#0a8549", blue: "#1557d6", amber: "#9c4a00", violet: "#b0249c",
        font: "Bangers", weight: 400, numberScale: 1.2, chart: "comic", radius: 6, line: 3, shadow: 5,
        scene: "comic", outfit: "cape", fur: "#9a8fa8", belly: "#f3e9f7"},
    {key: "hacker", name: "Hacker", blurb: "Green glow, falling code", dark: true,
        window: "#030a05", surface: "#081a0e", ink: "#c4ffd2",
        accent: "#39ff6a", mint: "#39e08a", blue: "#3f9bff", amber: "#ffc94a", violet: "#f5a3ff",
        font: "VT323", weight: 400, numberScale: 1.3, headingScale: 1.3, chart: "scan", radius: 2, line: 1, shadow: 0, mono: true,
        scene: "hacker", outfit: "headphones", fur: "#2f8f52", belly: "#a6f5bd"},
    // Colours come from the desktop palette; MonitorWindow fills them in.
    {key: "system", name: "My desktop", blurb: "Follows your desktop's colors and font", system: true,
        font: "", weight: 600, numberScale: 1, chart: "line", radius: 12, line: 1, shadow: 0,
        scene: "plain", outfit: "none", fur: "#9b8272", belly: "#e6d5c5"}
]

const scenes = [
    {key: "burrow", name: "Burrow", dark: true}, {key: "nightdrive", name: "Night road", dark: true},
    {key: "arcade", name: "Pixel sky", dark: true}, {key: "reef", name: "Reef", dark: true},
    {key: "comic", name: "Comic burst", dark: false}, {key: "hacker", name: "Code rain", dark: true}
]

const outfits = [
    {key: "headlamp", name: "Headlamp"}, {key: "shades", name: "Shades"}, {key: "crown", name: "Crown"},
    {key: "snorkel", name: "Snorkel"}, {key: "cape", name: "Cape"}, {key: "headphones", name: "Headphones"}
]

function find(key) { return themes.find(theme => theme.key === key) || themes[0] }

// Repeatable scatter for scene pieces, 0..1.
function scatter(index, salt) {
    const value = Math.sin(index * 127.1 + salt * 311.7) * 43758.5453
    return value - Math.floor(value)
}
