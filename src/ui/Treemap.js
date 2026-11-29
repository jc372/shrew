.pragma library

// Recursively divide along the longest visible side, preserving each row's area.
function layout(rows, width, height, measure) {
    const boxes = []
    if (rows.length && width > 0 && height > 0)
        partition(rows, 0, 0, width, height, measure, boxes)
    return boxes
}

function partition(rows, x, y, width, height, measure, boxes) {
    if (rows.length === 1) {
        boxes.push({row: rows[0], x: x, y: y, w: width, h: height})
        return
    }
    const total = rows.reduce((sum, row) => sum + measure(row), 0)
    let first = measure(rows[0])
    let split = 1
    while (split < rows.length - 1 && first + measure(rows[split]) / 2 < total / 2)
        first += measure(rows[split++])
    const ratio = first / total
    if (width >= height) {
        const boundary = width * ratio
        partition(rows.slice(0, split), x, y, boundary, height, measure, boxes)
        partition(rows.slice(split), x + boundary, y, width - boundary, height, measure, boxes)
    } else {
        const boundary = height * ratio
        partition(rows.slice(0, split), x, y, width, boundary, measure, boxes)
        partition(rows.slice(split), x, y + boundary, width, height - boundary, measure, boxes)
    }
}
