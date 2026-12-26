// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopInteraction
import SwiftUI

/// A Mac's Spaces as cards with their windows where they are, marked with their apps' icons. A tap goes
/// to a Space, or to a window's app on it. Where they do not all fit they are on pages, turned
/// sideways. Where the Mac tells only what is on screen, that is one card for each display, between
/// buttons for the Spaces beside it.
struct MacSpacesMap: View {
    let session: SessionModel
    let map: MacMap
    let images: AppIconImages
    /// Does it, with a tap of the haptics.
    let act: (() -> Void) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isScrolling = false
    /// Since the map last turned the page itself.
    @State private var isTurnedByHand = false
    /// The pages are of another size than when scrolling began.
    @State private var isBehind = false
    @Namespace private var places

    var body: some View {
        GeometryReader { proxy in
            let size = ViewSize(width: proxy.size.width, height: proxy.size.height)
            if map.showsEverySpace { grid(in: size) } else { onScreen(in: size) }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: map)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: session.macDesk.destination)
        // In the order of the Mac's own Mission Control.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-spaces")
    }

    private struct Place: Identifiable {
        var display: MacMap.Display
        var space: MacMap.Space
        var id: MacMap.Space.ID { space.id }
    }

    private struct PageID: Hashable { var page: Int }

    private func grid(in size: ViewSize) -> some View {
        let places = map.displays.flatMap { display in display.spaces.map { Place(display: display, space: $0) } }
        let display = map.displays[0].size
        let layout = MacMapLayout(spaces: places.count, aspect: display.width / display.height, in: size)
        let followed = session.followedDisplay(on: map).id
        let shown = places.firstIndex { $0.display.id == followed && session.macDesk.isShown($0.space.id, on: $0.display) }
        let aim = MacMapPaging(space: shown.map { places[$0].id }, layout: layout, page: shown.map(layout.page) ?? 0)
        return ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: MacMapLayout.spacing) {
                    ForEach((0..<layout.pages).map(PageID.init), id: \.self) { page in
                        self.page(layout.rows(ofPage: page.page, spaces: places.count).map { Array(places[$0]) }, in: layout)
                            // Read whole before the next.
                            .accessibilityElement(children: .contain)
                    }
                }
                .scrollTargetLayout()
                .overlay { marks }
                .frame(minHeight: size.height)
            }
            .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
            .scrollIndicators(.hidden)
            .scrollDisabled(layout.pages == 1)
            .clipShape(.rect(cornerRadius: KeyTone.surfaceRadius))
            .onChange(of: aim, initial: true) { old, new in
                switch new.turn(from: old, isScrolling: isScrolling, isTurnedByHand: isTurnedByHand) {
                case .now(let isAnimated): go(to: new, animated: isAnimated, with: reader)
                case .afterScrolling: isBehind = true
                case nil: break
                }
            }
            .onScrollPhaseChange { _, phase in
                isScrolling = phase == .tracking || phase == .interacting || phase == .decelerating
                if phase == .interacting || phase == .decelerating { isTurnedByHand = true }
                guard phase == .idle, isBehind else { return }
                go(to: aim, animated: true, with: reader)
            }
            // It may go under a finger.
            .onDisappear { (isScrolling, isTurnedByHand, isBehind) = (false, false, false) }
        }
    }

    private func go(to aim: MacMapPaging, animated: Bool, with reader: ScrollViewProxy) {
        (isTurnedByHand, isBehind) = (false, false)
        guard aim.layout.pages > 1 else { return }
        withAnimation(animated && !reduceMotion ? .snappy : nil) { reader.scrollTo(PageID(page: aim.page), anchor: .leading) }
    }

    private func page(_ rows: [[Place]], in layout: MacMapLayout) -> some View {
        VStack(spacing: MacMapLayout.rowSpacing) {
            ForEach(rows, id: \.first?.id) { row in
                HStack(spacing: MacMapLayout.spacing) {
                    ForEach(row) { place in card(place.space, on: place.display, size: layout.card) }
                    // A last row that is not full lines up with the others.
                    if layout.pages > 1, row.count < layout.columns { Spacer(minLength: 0) }
                }
            }
        }
        .frame(width: layout.pageWidth)
    }

    private func onScreen(in size: ViewSize) -> some View {
        let count = Double(map.displays.count)
        let room = size.width - 2 * (MacMapLayout.target + MacMapLayout.spacing) - MacMapLayout.spacing * (count - 1)
        let card = ViewSize(width: max(MacMapLayout.minimumCard.width, min(room / count, size.height * 1.8)), height: size.height)
        return HStack(spacing: MacMapLayout.spacing) {
            step(.previous, "chevron.left")
            ScrollView(.horizontal) {
                HStack(spacing: MacMapLayout.spacing) {
                    ForEach(map.displays) { display in
                        if let space = display.spaces.first { self.card(space, on: display, size: card) }
                    }
                }
                .overlay { marks }
                .frame(minWidth: room + MacMapLayout.spacing * (count - 1))
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollIndicators(.hidden)
            step(.next, "chevron.right")
        }
    }

    /// One edge for each display, which moves to the Space it shows.
    private var marks: some View {
        ForEach(map.displays) { display in
            if let space = display.spaces.first(where: { session.macDesk.isShown($0.id, on: display) }) {
                MapCardMark().matchedGeometryEffect(id: space.id, in: places, isSource: false)
            }
        }
    }

    private func step(_ step: MacSpaceStep, _ symbol: String) -> some View {
        Button { act { session.step(step) } } label: { Image(systemName: symbol).font(.title3.weight(.semibold)) }
            .buttonStyle(KeyCapButtonStyle())
            .frame(width: MacMapLayout.target)
            .accessibilityLabel(step.shortcut.title)
            .accessibilityShowsLargeContentViewer { Label(step.shortcut.title, systemImage: symbol) }
            .accessibilityIdentifier("space-\(step)")
    }

    private func card(_ space: MacMap.Space, on display: MacMap.Display, size: ViewSize) -> some View {
        SpaceCard(
            space: space, display: display, size: size, isShown: session.macDesk.isShown(space.id, on: display),
            showsDisplay: map.displays.count > 1, isOnlySpace: map.displays.count == 1 && display.spaces.count == 1,
            state: session.macDesk.state, icons: session.macDesk.icons, images: images
        ) { app in act { session.goToSpace(space.id, bringing: app) } }
        .matchedGeometryEffect(id: space.id, in: places)
    }
}

/// A Space with its windows in place. Where the card has room, each window has a target of its own;
/// the card's foot is always the Space's. On a smaller card everything goes to the Space. Holding
/// either lists the apps. A window stands for its app: the Mac lets nobody bring just one of an app's
/// windows forward without a permission this does without.
private struct SpaceCard: View {
    let space: MacMap.Space
    let display: MacMap.Display
    let size: ViewSize
    let isShown: Bool
    let showsDisplay: Bool
    let isOnlySpace: Bool
    let state: MacState?
    let icons: [MacState.App.ID: Data]
    let images: AppIconImages
    /// To the Space, and an app on it.
    let go: (MacState.App.ID?) -> Void
    @Environment(\.sessionAccent) private var accent

    var body: some View {
        // One app fills it: its target is the card.
        let targets = space.kind == .fullScreen ? .init() : MacMapLayout.targets(for: space.windows.map(\.frame), on: display.size, in: size)
        let side = max(16, min(space.kind == .fullScreen ? 44 : 30, size.height * 0.24))
        ZStack(alignment: .topLeading) {
            Button { go(nil) } label: {
                desktop(iconSide: targets.origins.isEmpty ? side : 0)
                    .overlay(alignment: .bottomLeading) { name }
                    .contentShape(.rect)
            }
            .buttonStyle(StripButtonStyle())
            .contextMenu { apps(space.apps) }
            .accessibilityLabel(title)
            .accessibilityValue(value)
            .accessibilityAddTraits(isShown ? .isSelected : [])
            .accessibilityShowsLargeContentViewer { title }
            .accessibilityActions { if targets.origins.isEmpty { apps(space.apps) } }
            .accessibilityIdentifier("space-\(space.id)")
            ForEach(Array(zip(space.windows, targets.origins)), id: \.0.id) { window, origin in
                Button { go(window.app) } label: {
                    icon(window.app, side: side)
                        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                        .frame(width: MacMapLayout.target, height: MacMapLayout.target)
                        .contentShape(.rect)
                }
                .buttonStyle(StripButtonStyle())
                .offset(x: origin.x, y: origin.y)
                .accessibilityLabel(Text(verbatim: appName(window.app)))
                .accessibilityHint("Goes to this Space and brings it to the front")
                .accessibilityShowsLargeContentViewer { Text(verbatim: appName(window.app)) }
                .accessibilityIdentifier("window-\(window.id)")
            }
            if let more = targets.more { overflow(Array(space.windows.dropFirst(targets.origins.count)), side: side).offset(x: more.x, y: more.y) }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: KeyTone.surfaceRadius))
        .flatOutline(!isShown, cornerRadius: KeyTone.surfaceRadius)
        .accessibilityElement(children: .contain)
    }

    // MARK: Words

    private var title: Text {
        switch space.kind {
        case .desktop(let number): isOnlySpace ? Text("Desktop") : Text("Desktop \(number)")
        case .fullScreen: space.windows.isEmpty ? Text("Full Screen") : Text(verbatim: space.apps.map(appName).formatted(.list(type: .and, width: .narrow)))
        case .shown: Text("On Screen")
        }
    }

    private var value: Text {
        let count = Text("^[\(space.windows.count) window](inflect: true)")
        let place = space.kind == .fullScreen ? Text("Full screen") : space.windows.isEmpty ? count
            : Text("\(count): \(space.apps.map(appName).formatted(.list(type: .and, width: .narrow)))")
        return showsDisplay && !display.name.isEmpty ? Text("\(place), \(display.name)") : place
    }

    private func appName(_ app: MacState.App.ID) -> String {
        state?.apps.first { $0.id == app }?.name ?? app.split(separator: ".").last.map(String.init) ?? app
    }

    private var name: some View {
        HStack(spacing: 4) {
            if showsDisplay { Image(systemName: !display.isBuiltIn ? "display" : state?.battery == nil ? "desktopcomputer" : "laptopcomputer") }
            if space.kind == .fullScreen { Image(systemName: "arrow.up.left.and.arrow.down.right") }
            title.lineLimit(1).minimumScaleFactor(0.8)
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .foregroundStyle(isShown ? accent.glyph : .primary)
        .background(isShown ? AnyShapeStyle(accent.tile) : AnyShapeStyle(.regularMaterial), in: .capsule)
        .padding(5)
    }

    // MARK: Windows

    private func apps(_ apps: [MacState.App.ID]) -> some View {
        ForEach(apps, id: \.self) { app in
            Button { go(app) } label: {
                Label {
                    Text(verbatim: appName(app))
                } icon: {
                    if let image = images.image(for: app, data: icons[app]) { Image(uiImage: image) } else { Image(systemName: "macwindow") }
                }
            }
            .accessibilityIdentifier("listed-app-\(app)")
        }
    }

    private func overflow(_ windows: [MacMap.Window], side: CGFloat) -> some View {
        Menu {
            apps(windows.apps)
        } label: {
            Text(verbatim: "+\(windows.count)")
                .font(.footnote.weight(.semibold).monospacedDigit())
                .minimumScaleFactor(0.7)
                .frame(width: side, height: side)
                .background(.regularMaterial, in: .rect(cornerRadius: KeyTone.cornerRadius))
                .frame(width: MacMapLayout.target, height: MacMapLayout.target)
                .contentShape(.rect)
        }
        .menuOrder(.fixed)
        .tint(.primary)
        .buttonStyle(StripButtonStyle())
        .accessibilityLabel(Text("^[\(windows.count) more window](inflect: true)"))
        .accessibilityIdentifier("more-windows-\(space.id)")
    }

    private func icon(_ app: MacState.App.ID, side: CGFloat) -> some View {
        MacAppIcon(name: appName(app), image: images.image(for: app, data: icons[app])).frame(width: side, height: side)
    }

    /// The front window is on top and lit. With `iconSide`, each has its app's icon.
    private func desktop(iconSide: CGFloat) -> some View {
        let x = size.width / display.size.width, y = size.height / display.size.height
        let isFullScreen = space.kind == .fullScreen
        // More would only be behind these.
        let windows = Array(space.windows.prefix(40).enumerated())
        return ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.20, green: 0.27, blue: 0.42), Color(red: 0.36, green: 0.34, blue: 0.48)], startPoint: .top, endPoint: .bottom)
            ForEach(windows.reversed(), id: \.element.id) { index, window in
                let isFront = isShown && index == 0
                let radius: CGFloat = isFullScreen ? 0 : min(6, size.height * 0.06)
                let width = window.frame.width * x, height = window.frame.height * y
                RoundedRectangle(cornerRadius: radius)
                    .fill(Color(white: isFront ? 0.52 : 0.40))
                    .overlay(alignment: .top) {
                        // Its title bar, so that it reads as a window.
                        if !isFullScreen { Rectangle().fill(.white.opacity(isFront ? 0.28 : 0.14)).frame(height: max(3, min(8, size.height * 0.06))) }
                    }
                    .clipShape(.rect(cornerRadius: radius))
                    .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(isFront ? accent.glyph : .black.opacity(0.55), lineWidth: isFront ? 1.5 : 1) }
                    .overlay { if iconSide > 0 { icon(window.app, side: min(iconSide, height * 0.8, width * 0.8)) } }
                    .frame(width: width, height: height)
                    .offset(x: window.frame.x * x, y: window.frame.y * y)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// An app's icon as the computer sent it, or its initial until then.
struct MacAppIcon: View {
    let name: String
    let image: UIImage?

    var body: some View {
        if let image {
            Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
        } else {
            GeometryReader { proxy in
                RoundedRectangle(cornerRadius: proxy.size.width * 0.23)
                    .fill(Color(uiColor: .systemGray4))
                    .padding(proxy.size.width * 0.07)
                    .overlay {
                        Text(verbatim: String(name.prefix(1)))
                            .font(.system(size: proxy.size.width * 0.45, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
            }
        }
    }
}
