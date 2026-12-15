// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import RemoteDesktopInteraction

/// Where the Mac keyboard sits on the input deck, and which parts of the deck beside the keys are
/// big enough to work as a trackpad.
///
/// The keys come first: they are laid out at full size, and only room they do not need becomes
/// trackpad. Spare height becomes a band below the keys, or one above and one below when there is
/// enough for both, so a stroke can start with room to go either way. A deck too short for full-size
/// rows has no spare height; if its keys are also much wider than tall, a column at the right takes
/// the excess width, which brings the keys nearer to square.
///
/// All rectangles are in the coordinates of the deck's surface (the deck less its margin), in
/// points, origin top-left. The trackpad alone is the whole surface.
public struct DeckLayout: Sendable, Hashable {
    /// The rows of keys that fit: without the function row on a short deck.
    public var keyboard: MacKeyboardLayout
    public var keys: ViewRect
    /// Each key and where it is: the keyboard drawn and the touches read with the same geometry.
    public var keyFrames: [KeyFrame]
    /// The width of a key one unit wide, with the gap after it, in points.
    public var keyUnit: Double

    public struct KeyFrame: Sendable, Hashable {
        public var key: MacKeyboardLayout.Key
        public var frame: ViewRect
    }
    /// The parts of the surface beside the keys that work as a trackpad: none, one, or a band above
    /// and a band below.
    public var trackpadRegions: [ViewRect]
    /// The remote picture, when the deck lies over the whole stage: touches there are never the deck's.
    public var picture: ViewRect?
    /// The deck lies over the stage rather than fill a pane of its own.
    public var isOverStage = false
    /// The button that switches between the keyboard and the trackpad alone. It lies on the trackpad
    /// region nearest the bottom right corner, or in that corner when there is none, so that it stays
    /// where it is when the keys go.
    public var trackpadButton: ViewRect

    /// The trackpad once it has grown over the keys: its regions, the keys' place and the gaps between
    /// them, which overlap so that all of it is one surface.
    public var grownTrackpadRegions: [ViewRect] {
        let gap = Self.keySpacing
        // Reaching a little into what it joins, so that no line is left between them.
        let overlap = 1.0
        let joints = trackpadRegions.flatMap { region -> [ViewRect] in
            let left = max(region.minX, keys.minX), right = min(region.maxX, keys.maxX)
            let top = max(region.minY, keys.minY), bottom = min(region.maxY, keys.maxY)
            var joints: [ViewRect] = []
            if right > left {
                for edge in [keys.minY - gap, keys.maxY] where abs(edge - region.maxY) < 1 || abs(edge + gap - region.minY) < 1 {
                    joints.append(ViewRect(x: left, y: edge - overlap, width: right - left, height: gap + 2 * overlap))
                }
            }
            if bottom > top {
                for edge in [keys.minX - gap, keys.maxX] where abs(edge - region.maxX) < 1 || abs(edge + gap - region.minX) < 1 {
                    joints.append(ViewRect(x: edge - overlap, y: top, width: gap + 2 * overlap, height: bottom - top))
                }
            }
            return joints
        }
        return trackpadRegions + [keys] + joints
    }

    /// The tallest a row of keys is drawn; a row of the function keys is ``MacKeyboardLayout/Row/heightFactor`` of it.
    public static let maximumRowHeight = 54.0
    /// The height of a row when the keys stand on the bottom edge and nothing says otherwise: with the
    /// others, about as tall as the system keyboard with the bar above it.
    public static let uprightRowHeight = 54.0
    /// The least a row can be made to match a system keyboard.
    static let minimumUprightRowHeight = 40.0
    /// The height of a row that makes `rows` of them `height` tall together, or `nil` when that is too
    /// little to type on.
    public static func rowHeight(rows: Int, height: Double) -> Double? {
        let row = (height - keySpacing * Double(rows - 1)) / Double(max(rows, 1))
        return row >= minimumUprightRowHeight ? row : nil
    }

    /// The gap between neighbouring keys, and between the keys and a trackpad region.
    public static let keySpacing = 4.0
    /// A deck narrower than this has the keys of ``MacKeyboardLayout/narrow`` upright: an iPhone's.
    public static let narrowWidth = 500.0
    /// The height of those keys' rows: theirs alone, whatever the system keyboard's. With keys 35 points
    /// wide, about the shape of the system keyboard's, and the rest of the height is trackpad.
    public static let narrowRowHeight = 48.0
    /// The least height the keys need to keep the function row.
    static let functionRowMinimumHeight = 250.0
    /// The thinnest band worth touching.
    static let minimumBand = 36.0
    /// The narrowest column worth touching.
    static let minimumColumn = 120.0
    /// Rows at this fraction of full height or less count as squeezed.
    static let squeezedRows = 0.92
    /// How much wider than tall a key's cell has to be before a column is taken from the keys' width.
    static let wideKeyRatio = 1.25
    /// The width of a key's cell, as a multiple of its height, that a column leaves the keys with.
    static let columnKeyRatio = 1.1

    /// - Parameter keysAtBottom: The keys stand on the bottom edge and all the room above them is
    ///   one trackpad, as on a laptop held upright, rather than centred between two bands. The
    ///   function row is then as tall as the others: there is room to spare.
    /// - Parameter bottomRowHeight: With `keysAtBottom`, the height of a row.
    /// - Parameter keyboard: The keys to lay out; by default the full keyboard, or as much of it as the
    ///   height allows.
    public init(
        in size: ViewSize,
        keysAtBottom: Bool = false,
        bottomRowHeight: Double = uprightRowHeight,
        keyboard given: MacKeyboardLayout? = nil
    ) {
        let gap = Self.keySpacing
        let whole = ViewRect(size: ViewSize(width: max(0, size.width), height: max(0, size.height)))
        var keyboard = given ?? (whole.height >= Self.functionRowMinimumHeight ? .ansi : .ansiCompact)
        if keysAtBottom {
            keyboard.rows = keyboard.rows.map { row in
                var row = row
                row.heightFactor = 1
                return row
            }
        }
        let weights = keyboard.rows.reduce(0) { $0 + $1.heightFactor }
        let gaps = gap * Double(keyboard.rows.count - 1)
        let rowHeight = keysAtBottom ? bottomRowHeight : Self.maximumRowHeight
        let fullHeight = rowHeight * weights + gaps
        self.keyboard = keyboard

        let spare = whole.height - fullHeight
        if keysAtBottom, spare - gap >= Self.minimumBand {
            keys = ViewRect(x: 0, y: spare.rounded(), width: whole.width, height: fullHeight)
            trackpadRegions = [ViewRect(x: 0, y: 0, width: whole.width, height: keys.minY - gap)]
        } else if spare / 2 - gap >= Self.minimumBand {
            keys = ViewRect(x: 0, y: (spare / 2).rounded(), width: whole.width, height: fullHeight)
            trackpadRegions = [
                ViewRect(x: 0, y: 0, width: whole.width, height: keys.minY - gap),
                ViewRect(x: 0, y: keys.maxY + gap, width: whole.width, height: whole.height - keys.maxY - gap),
            ]
        } else if spare - gap >= Self.minimumBand {
            keys = ViewRect(x: 0, y: 0, width: whole.width, height: fullHeight)
            trackpadRegions = [ViewRect(x: 0, y: keys.maxY + gap, width: whole.width, height: whole.height - keys.maxY - gap)]
        } else {
            keys = whole
            trackpadRegions = []
            let rowUnit = (whole.height - gaps) / weights
            let keyUnit = (whole.width + gap) / keyboard.unitWidth
            if rowUnit > 0, rowUnit <= Self.maximumRowHeight * Self.squeezedRows, keyUnit / rowUnit > Self.wideKeyRatio {
                let keysWidth = (rowUnit * Self.columnKeyRatio * keyboard.unitWidth - gap).rounded()
                let column = whole.width - keysWidth - gap
                if column >= Self.minimumColumn {
                    keys.width = keysWidth
                    trackpadRegions = [ViewRect(x: keys.maxX + gap, y: 0, width: column, height: whole.height)]
                }
            }
        }

        (keyFrames, keyUnit) = Self.frames(of: keyboard, in: keys, rowCap: rowHeight)

        let home = trackpadRegions.last ?? whole
        let margin = min(8.0, max(2, (home.height - 32) / 2))
        let height = min(40, home.height - 2 * margin)
        let width = min(52, home.width - 2 * margin)
        trackpadButton = ViewRect(
            x: home.maxX - margin - width,
            y: home.height < 60 ? home.midY - height / 2 : home.maxY - margin - height,
            width: max(0, width),
            height: max(0, height)
        )
    }

    // MARK: Over the stage

    /// The margin the deck keeps from the screen's edges.
    public static let margin = 6.0
    /// The most of the stage's height that the keys take, margin included: on an iPhone on its side,
    /// about what the system keyboard and the bar above it do.
    static let overlayShare = 0.6
    /// The function row's height over the stage, relative to the others'.
    static let overlayFunctionRowFactor = 0.75

    /// How far up from the bottom of a stage of this height the picture gives way to the deck. The same
    /// with the keys or without, so that going between the two leaves the picture where it is.
    public static func overlap(inStageOfHeight height: Double) -> Double {
        // The picture stands right on the keys: the trackpad is at its sides.
        overlayKeysHeight(inStageOfHeight: height) + margin + keySpacing
    }

    private static func overlayKeysHeight(inStageOfHeight height: Double) -> Double {
        let keyboard = overlayKeyboard
        let full = maximumRowHeight * keyboard.unitHeight + keySpacing * Double(keyboard.rows.count - 1)
        return max(0, min(full, (height * overlayShare).rounded() - margin))
    }

    private static var overlayKeyboard: MacKeyboardLayout {
        var keyboard = MacKeyboardLayout.ansi
        keyboard.rows[0].heightFactor = overlayFunctionRowFactor
        return keyboard
    }

    /// The deck over a whole stage, in the stage's coordinates: the keys on the bottom edge, at one side
    /// of it or all along it, and everything that is neither keys nor picture one trackpad. The regions
    /// overlap or touch, so that it is in one piece wherever the picture and the keys let it be.
    ///
    /// - Parameter picture: Where the remote picture is drawn; only what shows above the deck counts.
    /// - Parameter housing: What the camera housing takes at either side. Keys keep clear of it; the
    ///   trackpad does not.
    public static func overStage(
        _ size: ViewSize,
        picture: ViewRect,
        placement: KeyboardPlacement,
        showsKeys: Bool,
        housing: ViewInsets = .zero
    ) -> DeckLayout {
        let gap = keySpacing
        let left = margin, top = margin, right = size.width - margin, bottom = size.height - margin
        var layout = DeckLayout(in: .zero)
        layout.isOverStage = true
        layout.keyboard = overlayKeyboard

        let keysHeight = overlayKeysHeight(inStageOfHeight: size.height)
        let firstKey = max(left, housing.left), lastKey = min(right, size.width - housing.right)
        var keysWidth = max(0, lastKey - firstKey)
        if placement != .full {
            // Keys a little wider than tall, and the rest beside them is trackpad.
            let rowHeight = (keysHeight - gap * Double(layout.keyboard.rows.count - 1)) / layout.keyboard.unitHeight
            keysWidth = min(keysWidth, ((rowHeight + gap) * columnKeyRatio * layout.keyboard.unitWidth - gap).rounded())
        }
        layout.keys = ViewRect(x: placement == .right ? lastKey - keysWidth : firstKey, y: bottom - keysHeight, width: keysWidth, height: keysHeight)
        (layout.keyFrames, layout.keyUnit) = frames(of: layout.keyboard, in: layout.keys)

        // The picture ends where the deck begins, whatever of it runs on below.
        let limit = size.height - overlap(inStageOfHeight: size.height)
        let pictureLeft = min(max(picture.minX, 0), size.width), pictureRight = min(max(picture.maxX, 0), size.width)
        let pictureBottom = min(max(picture.maxY, 0), limit)
        let hasPicture = pictureRight > pictureLeft && pictureBottom > max(0, picture.minY)
        layout.picture = hasPicture
            ? ViewRect(x: pictureLeft, y: max(0, picture.minY), width: pictureRight - pictureLeft, height: pictureBottom - max(0, picture.minY))
            : nil

        let keysTop = showsKeys ? layout.keys.minY - gap : bottom
        let below = hasPicture ? pictureBottom + gap : top
        var regions: [ViewRect] = []
        func add(_ minX: Double, _ minY: Double, _ maxX: Double, _ maxY: Double) {
            guard maxX - minX >= minimumBand, maxY - minY >= minimumBand else { return }
            regions.append(ViewRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
        }
        add(left, below, right, keysTop)
        if showsKeys {
            add(left, below, layout.keys.minX - gap, bottom)
            add(layout.keys.maxX + gap, below, right, bottom)
        }
        if hasPicture {
            add(left, top, pictureLeft - gap, keysTop)
            add(pictureRight + gap, top, right, keysTop)
            if showsKeys {
                // Past the keys' end a side runs on down beside them, with no gap where they meet.
                add(left, top, min(pictureLeft, layout.keys.minX) - gap, bottom)
                add(max(pictureRight, layout.keys.maxX) + gap, top, right, bottom)
            }
        }
        // The largest first: to VoiceOver each is an element, and the first is the one to land on.
        layout.trackpadRegions = regions.sorted { $0.width * $0.height > $1.width * $1.height }
        return layout
    }

    /// The trackpad over a stage with no keys on it: all that the picture leaves of it, down to `bottom`.
    /// `nil` when the picture leaves nothing worth drawing. The picture is its own to the last point, also
    /// within the margin that the trackpad keeps from the screen's edges.
    public static func aroundPicture(_ picture: ViewRect, in size: ViewSize, bottom: Double) -> DeckLayout? {
        let left = max(0, picture.minX), right = min(size.width, picture.maxX)
        let top = max(0, picture.minY), end = min(size.height, picture.maxY)
        guard right > left, end > top else { return nil }
        var layout = DeckLayout(in: .zero)
        layout.isOverStage = true
        layout.keys = .zero
        layout.keyFrames = []
        layout.picture = ViewRect(x: left, y: top, width: right - left, height: end - top)
        var regions: [ViewRect] = []
        func add(_ minX: Double, _ minY: Double, _ maxX: Double, _ maxY: Double) {
            guard maxX - minX >= minimumBand, maxY - minY >= minimumBand else { return }
            regions.append(ViewRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
        }
        add(margin, margin, left - keySpacing, bottom)
        add(right + keySpacing, margin, size.width - margin, bottom)
        add(margin, margin, size.width - margin, top - keySpacing)
        add(margin, end + keySpacing, size.width - margin, bottom)
        guard !regions.isEmpty else { return nil }
        layout.trackpadRegions = regions.sorted { $0.width * $0.height > $1.width * $1.height }
        return layout
    }

    /// Rows as tall as the height allows up to ``maximumRowHeight``, keys as wide as the width
    /// allows, both centred in `rect` with ``keySpacing`` between them.
    private static func frames(of keyboard: MacKeyboardLayout, in rect: ViewRect, rowCap: Double = maximumRowHeight) -> ([KeyFrame], Double) {
        let gap = keySpacing
        let unit = max(1, (rect.width + gap) / keyboard.unitWidth)
        let weights = keyboard.rows.reduce(0) { $0 + $1.heightFactor }
        let rowUnit = max(1, (rect.height - gap * Double(keyboard.rows.count - 1)) / weights)
        let heights = keyboard.rows.map { min(rowCap, rowUnit * $0.heightFactor) }
        var y = rect.y + (rect.height - (heights.reduce(0, +) + gap * Double(heights.count - 1))) / 2
        var frames: [KeyFrame] = []
        for (row, height) in zip(keyboard.rows, heights) {
            let width = unit * row.unitWidth - gap
            var x = rect.x + (rect.width - width) / 2
            for key in row.keys {
                let keyWidth = max(1, unit * key.width - gap)
                let halfHeight = (height - gap) / 2
                switch key.half {
                case .upper:
                    // Its column is the lower key's, which comes next and moves on past it.
                    frames.append(KeyFrame(key: key, frame: ViewRect(x: x, y: y, width: keyWidth, height: halfHeight)))
                case .lower:
                    frames.append(KeyFrame(key: key, frame: ViewRect(x: x, y: y + halfHeight + gap, width: keyWidth, height: halfHeight)))
                    x += keyWidth + gap
                case nil:
                    frames.append(KeyFrame(key: key, frame: ViewRect(x: x, y: y, width: keyWidth, height: height)))
                    x += keyWidth + gap
                }
            }
            y += height + gap
        }
        return (frames, unit)
    }
}
