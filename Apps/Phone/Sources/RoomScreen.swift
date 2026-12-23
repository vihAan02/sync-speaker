import ARKit
import SwiftUI

/// Room tab: scan the room, tap each speaker in the camera view to place it, then walk around and listen.
struct RoomScreen: View {
    let connection: LeaderConnection
    let tracker: RoomTracker
    /// This iPhone, while it plays too. It moves with the listener, so it can't be placed.
    let ownSpeaker: SpeakerID?
    @State private var selected: SpeakerID = .a
    @State private var showMap = true
    @State private var showConnect = false
    @State private var notice: String?
    @State private var placements = 0

    var body: some View {
        ZStack {
            if RoomTracker.isSupported {
                ARRoomView(session: tracker.session, overlay: overlay, onTap: handleTap).ignoresSafeArea()
            } else {
                Color.black.ignoresSafeArea()
            }
            VStack(spacing: 10) {
                StatusBar(connection: connection, tracker: tracker) { showConnect = true }
                if [.scanning, .placing, .listening].contains(tracker.phase), RoomTracker.isSupported {
                    StepIndicator(phase: tracker.phase)
                }
                if let banner {
                    Label(banner, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote.weight(.medium))
                        .pill(.orange.opacity(0.9))
                        .foregroundStyle(.black)
                        .transition(.opacity)
                }
                if tracker.phase == .placing, RoomTracker.isSupported {
                    Text(tracker.anchors[selected] == nil
                         ? "Tap \(selectedName) on screen"
                         : "Tap to move \(selectedName)")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .pill(.ultraThinMaterial)
                }
                Spacer()
                card
            }
            .padding()
            .animation(.snappy, value: tracker.phase)
            .animation(.snappy, value: banner)
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: placements)
        .sheet(isPresented: $showConnect) {
            ConnectSheet(connection: connection)
                .presentationDetents([.medium, .large])
        }
        .onChange(of: connection.isConnected) { _, connected in
            if connected { showConnect = false }
        }
    }

    private var speakers: [RoomSpeaker] { connection.speakers.filter { $0.id != ownSpeaker } }

    private var selectedName: String {
        speakers.first { $0.id == selected }?.name ?? "speaker \(selected.rawValue)"
    }

    private var overlay: RoomOverlay {
        RoomOverlay(
            phase: tracker.phase, selected: tracker.phase == .placing ? selected : nil, showMap: showMap,
            following: connection.state?.spatialMode != .off,
            renders: Dictionary(uniqueKeysWithValues: speakers.compactMap { speaker in
                connection.render(of: speaker.id).map { (speaker.id, $0) }
            }),
            kinds: Dictionary(uniqueKeysWithValues: speakers.map { ($0.id, $0.kind) }))
    }

    private var banner: String? {
        notice ?? (tracker.interrupted ? "Tracking paused. Point at the room to recover." : nil)
    }

    @ViewBuilder private var card: some View {
        if let failure = tracker.failure {
            Card(title: "AR stopped", systemImage: "exclamationmark.triangle", message: failure) {}
        } else if !RoomTracker.isSupported {
            Card(title: "Room mapping needs an iPhone", systemImage: "arkit",
                 message: "ARKit isn't available here. Run SyncSpeaker on an iPhone to scan your room and place the speakers. "
                     + "The other tabs still work.") {
                Button(connection.isConnected ? "Connected" : "Connect to leader") { showConnect = true }
                    .buttonStyle(.bordered)
                    .disabled(connection.isConnected)
            }
        } else {
            switch tracker.phase {
            case .choose: ChooseCard(tracker: tracker)
            case .relocalizing: RelocalizingCard(tracker: tracker)
            case .scanning: ScanCard(tracker: tracker)
            case .placing: PlaceCard(tracker: tracker, speakers: speakers, selected: $selected)
            case .listening: ListenCard(connection: connection, tracker: tracker, speakers: speakers, showMap: $showMap) { showConnect = true }
            }
        }
    }

    private func handleTap(_ tap: ARRoomView.Tap) {
        guard tracker.phase == .placing else { return }
        switch tap {
        case .marker(let speaker):
            selected = speaker
        case .surface(let point):
            tracker.placeSpeaker(selected, at: point)
            placements += 1
            // Move on to the next speaker still waiting for a spot.
            if let next = speakers.first(where: { tracker.anchors[$0.id] == nil }) { selected = next.id }
        case .miss:
            flash("Nothing mapped there yet. Scan that spot, then tap again.")
        }
    }

    private func flash(_ text: String) {
        notice = text
        Task {
            try? await Task.sleep(for: .seconds(3))
            if notice == text { notice = nil }
        }
    }
}

// MARK: Chrome

private struct StatusBar: View {
    let connection: LeaderConnection
    let tracker: RoomTracker
    let onConnect: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onConnect) {
                Label(connectionText, systemImage: connection.isConnected ? "wifi" : "wifi.exclamationmark")
                    .lineLimit(1)
            }
            .tint(.primary)
            Spacer()
            Text(trackingText).foregroundStyle(.secondary)
        }
        .font(.footnote.weight(.medium))
        .pill(.ultraThinMaterial)
    }

    private var connectionText: String {
        let name = connection.current?.name ?? "leader"
        return switch connection.status {
        case .disconnected: "Not connected"
        case .connecting: "Connecting to \(name)…"
        case .connected: name
        }
    }

    private var trackingText: String {
        switch tracker.tracking {
        case .notStarted: "AR starting"
        case .normal: tracker.locked ? "Locked" : "Tracking"
        case .limited(let reason): reason.prefix(1).uppercased() + reason.dropFirst()
        case .notAvailable: "No AR"
        }
    }
}

private struct StepIndicator: View {
    let phase: RoomTracker.Phase

    private let steps: [(RoomTracker.Phase, String)] = [(.scanning, "Scan"), (.placing, "Place"), (.listening, "Listen")]

    var body: some View {
        let current = steps.firstIndex { $0.0 == phase } ?? 0
        HStack(spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(spacing: 5) {
                    Image(systemName: index < current ? "checkmark.circle.fill" : "\(index + 1).circle\(index == current ? ".fill" : "")")
                    Text(step.1)
                }
                .foregroundStyle(index <= current ? .primary : .secondary)
                if index < steps.count - 1 {
                    Rectangle().fill(.secondary.opacity(0.4)).frame(width: 16, height: 1)
                }
            }
        }
        .font(.caption.weight(.semibold))
        .pill(.ultraThinMaterial, horizontal: 12, vertical: 6)
    }
}

// MARK: Phase cards

private struct ChooseCard: View {
    let tracker: RoomTracker

    var body: some View {
        Card(title: "Restore your room?",
             message: "You've mapped a room before. Restore it to skip scanning and keep your speaker spots, as long as they haven't moved.") {
            Button(action: tracker.resumeSavedRoom) {
                Label("Restore saved room", systemImage: "arrow.counterclockwise").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Button(action: tracker.scanNewRoom) {
                Label("Scan a new room", systemImage: "viewfinder").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
    }
}

private struct RelocalizingCard: View {
    let tracker: RoomTracker

    var body: some View {
        Card(title: "Looking for your room…", busy: true,
             message: "Point the phone at the speakers and the area around them, from about where you scanned last time.") {
            Button("Scan a new room instead", action: tracker.scanNewRoom).buttonStyle(.bordered)
        }
    }
}

private struct ScanCard: View {
    let tracker: RoomTracker

    var body: some View {
        Card(title: "Scan your room", message: RoomTracker.supportsMesh
             ? "Sweep the phone slowly over the floor, walls and desks, including all your speakers. Colored mesh shows what's mapped."
             : "Walk slowly around the room and point at the floor, walls and the desks your speakers sit on. Surfaces light up as they're found.") {
            MappingMeter(mapping: tracker.mapping, area: tracker.surfaceArea)
            if RoomTracker.supportsMesh { ClassLegend() }
            Button(action: tracker.placeSpeakers) {
                Text(tracker.isReadyToPlace ? "Done, place speakers" : "Keep scanning…").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!tracker.isReadyToPlace)
            if let notice = tracker.roomNotice {
                Text(notice).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct MappingMeter: View {
    let mapping: ARFrame.WorldMappingStatus
    let area: Float

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(1...3, id: \.self) { level in
                    Capsule()
                        .fill(level <= mapping.rawValue ? Color.green : Color.secondary.opacity(0.25))
                        .frame(height: 6)
                }
            }
            HStack {
                Text(label)
                Spacer()
                Text(String(format: "%.1f m² mapped", area)).monospacedDigit()
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
        }
        .animation(.easeOut, value: mapping)
    }

    private var label: String {
        switch mapping {
        case .limited: "Mapping, keep moving"
        case .extending: "Good map, add more if you like"
        case .mapped: "This area is mapped"
        default: "Starting"
        }
    }
}

private struct ClassLegend: View {
    private let items: [(String, Int)] = [("Floor", 2), ("Wall", 1), ("Table", 4), ("Seat", 5)]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(items, id: \.1) { name, index in
                HStack(spacing: 4) {
                    Circle().fill(Color(uiColor: RoomScene.classColors[index])).frame(width: 8, height: 8)
                    Text(name)
                }
            }
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(.secondary)
    }
}

private struct PlaceCard: View {
    let tracker: RoomTracker
    let speakers: [RoomSpeaker]
    @Binding var selected: SpeakerID

    var body: some View {
        Card(title: "Place your speakers") {
            SpeakerRow(speakers: speakers, focus: selected) { speaker in
                PlacementChip(tracker: tracker, speaker: speaker, selected: speaker.id == selected) { selected = speaker.id }
            }

            HStack {
                Menu {
                    Button("Use phone position for speaker \(selected.rawValue)") {
                        tracker.placeSpeaker(selected, at: tracker.position)
                    }
                    Button("Scan more of the room", action: tracker.scanMore)
                    Button("Start over", role: .destructive, action: tracker.scanNewRoom)
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
                .accessibilityLabel("More")
                Spacer()
                Button("Start listening", systemImage: "ear", action: tracker.startListening)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!tracker.canListen)
            }
            Text("Tip: for the most accurate spot, hold the phone against a speaker and choose “Use phone position” from the ⋯ menu.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onChange(of: speakers, initial: true) {
            if !speakers.contains(where: { $0.id == selected }), let first = speakers.first { selected = first.id }
        }
    }
}

/// Speakers side by side. More than two scroll sideways, with the next one peeking in.
private struct SpeakerRow<Tile: View>: View {
    let speakers: [RoomSpeaker]
    /// Scrolled into view when it changes.
    let focus: SpeakerID?
    @ViewBuilder let tile: (RoomSpeaker) -> Tile

    var body: some View {
        let scrolls = speakers.count > 2
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(speakers) { speaker in
                        tile(speaker)
                            .containerRelativeFrame(.horizontal, count: scrolls ? 9 : max(speakers.count, 1), span: scrolls ? 4 : 1, spacing: 8)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: focus) { withAnimation { reader.scrollTo(focus) } }
        }
    }
}

private struct PlacementChip: View {
    let tracker: RoomTracker
    let speaker: RoomSpeaker
    let selected: Bool
    let onSelect: () -> Void

    var body: some View {
        let distance = tracker.distance(to: speaker.id)
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(speaker.id.rawValue).font(.headline)
                    Spacer()
                    Image(systemName: distance == nil ? "circle.dashed" : "checkmark.circle.fill")
                        .foregroundStyle(distance == nil ? Color.secondary : Color.green)
                }
                Text(speaker.name).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(distance.map { String(format: "%.2f m from you", $0) } ?? "Not placed yet")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .tile()
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.green, lineWidth: selected ? 2 : 0) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ListenCard: View {
    let connection: LeaderConnection
    let tracker: RoomTracker
    let speakers: [RoomSpeaker]
    @Binding var showMap: Bool
    let onConnect: () -> Void
    @State private var pendingFollow: Bool?

    var body: some View {
        Card(title: "Walk around and listen") {
            if !connection.isConnected {
                HStack {
                    Label("Connect to your leader Mac to hear it", systemImage: "wifi.exclamationmark")
                        .font(.caption)
                    Spacer()
                    Button("Connect", action: onConnect).buttonStyle(.bordered).controlSize(.small)
                }
            }
            SpeakerRow(speakers: speakers, focus: nil) { speaker in
                SpeakerTile(connection: connection, tracker: tracker, speaker: speaker)
            }
            RoomMiniMap(tracker: tracker, connection: connection).frame(height: 100)

            HStack(spacing: 8) {
                ChipToggle(title: "Follow me", systemImage: "figure.walk", isOn: Binding(
                    get: { pendingFollow ?? (connection.state?.spatialMode != .off) },
                    set: { value in
                        pendingFollow = value
                        connection.send(.spatialMode(value ? .sweetSpot : .off))
                    }))
                ChipToggle(title: "Lock spot", systemImage: "lock", isOn: Binding(
                    get: { tracker.locked },
                    set: { tracker.setLocked($0) }))
                ChipToggle(title: "Map", systemImage: "square.grid.3x3", isOn: $showMap)
            }

            HStack {
                Button("Move speakers", action: tracker.placeSpeakers)
                    .buttonStyle(.bordered)
                Spacer()
                Button("New scan", role: .destructive, action: tracker.scanNewRoom)
                    .buttonStyle(.bordered)
            }
            Text(tracker.roomNotice ?? "Turn Follow me off and on to hear the difference. Lock your spot to put the phone down.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onChange(of: connection.state?.spatialMode) { pendingFollow = nil }
    }
}

private struct SpeakerTile: View {
    let connection: LeaderConnection
    let tracker: RoomTracker
    let speaker: RoomSpeaker

    var body: some View {
        let render = connection.render(of: speaker.id)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(speaker.id.rawValue).font(.caption.weight(.bold))
                Text(speaker.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack {
                Text(tracker.distance(to: speaker.id).map { String(format: "%.2f m", $0) } ?? "–")
                    .font(.title3.weight(.semibold).monospacedDigit())
                Spacer(minLength: 0)
                if let render {
                    Text(render.role.shortName)
                        .font(.caption2.weight(.bold))
                        .lineLimit(1)
                        .pill(Color(uiColor: RoomScene.color(for: render.role)), horizontal: 6, vertical: 2)
                        .foregroundStyle(.black)
                }
            }
            Text(render.map { String(format: "%.1f ms · %+.1f dB", $0.delaySeconds * 1000, 20 * log10(max($0.gain, 0.001))) }
                 ?? "Not connected")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .tile()
    }
}

private struct ChipToggle: View {
    let title: String
    let systemImage: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            Label(title, systemImage: systemImage)
                .labelStyle(.titleAndIcon)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.bordered)
        .tint(isOn ? .accentColor : .secondary)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// The panel at the bottom of the screen: a title, an optional message, then whatever the step needs.
private struct Card<Content: View>: View {
    var title: String
    var systemImage: String?
    var busy = false
    var message: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: systemImage == nil ? 12 : 10) {
            if let systemImage {
                Label(title, systemImage: systemImage).font(.headline)
            } else {
                HStack(spacing: 10) {
                    if busy { ProgressView() }
                    Text(title).font(.headline)
                }
            }
            if let message { Text(message).font(.subheadline).foregroundStyle(.secondary) }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}

private extension View {
    func tile() -> some View {
        padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground).opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
    }

    func pill(_ background: some ShapeStyle, horizontal: CGFloat = 14, vertical: CGFloat = 8) -> some View {
        padding(.horizontal, horizontal).padding(.vertical, vertical).background(background, in: Capsule())
    }
}

// MARK: Connect

struct ConnectSheet: View {
    let connection: LeaderConnection
    @State private var manualHost = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if connection.leaders.isEmpty {
                        Label("Looking for SyncSpeaker on this network…", systemImage: "antenna.radiowaves.left.and.right")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(connection.leaders) { leader in
                        Button(leader.name, systemImage: "laptopcomputer") { connection.connect(to: leader) }
                    }
                } header: {
                    Text("Leader Macs")
                } footer: {
                    if let error = connection.lastError {
                        Label(error + " Retrying…", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
                Section("Or enter a host") {
                    HStack {
                        TextField("MacBook.local", text: $manualHost)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit { connection.connect(manualHost: manualHost) }
                        Button("Go") { connection.connect(manualHost: manualHost) }
                    }
                }
            }
            .navigationTitle("Connect")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: Mini map

/// Top-down sketch of the placed speakers and the listener, colored by the part each speaker plays.
struct RoomMiniMap: View {
    let tracker: RoomTracker
    let connection: LeaderConnection

    var body: some View {
        Canvas { context, size in
            let me = tracker.position.ground
            let points = tracker.anchors.values.map(\.ground) + [me]
            let minX = points.map(\.x).min()! - 0.6, maxX = points.map(\.x).max()! + 0.6
            let minZ = points.map(\.y).min()! - 0.6, maxZ = points.map(\.y).max()! + 0.6
            let scale = min(Float(size.width) / (maxX - minX), Float(size.height) / (maxZ - minZ))
            func screen(_ p: SIMD2<Float>) -> CGPoint {
                CGPoint(x: CGFloat((p.x - (minX + maxX) / 2) * scale) + size.width / 2,
                        y: CGFloat((p.y - (minZ + maxZ) / 2) * scale) + size.height / 2)
            }
            let m = screen(me)
            for (speaker, anchor) in tracker.anchors {
                let s = screen(anchor.ground)
                let color = connection.render(of: speaker).map { Color(uiColor: RoomScene.color(for: $0.role)) }
                var ray = Path()
                ray.move(to: s)
                ray.addLine(to: m)
                context.stroke(ray, with: .color(.secondary.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                context.fill(Path(roundedRect: CGRect(x: s.x - 14, y: s.y - 10, width: 28, height: 20), cornerRadius: 5),
                             with: .color(color ?? .primary))
                context.draw(Text(speaker.rawValue).font(.caption.bold()).foregroundColor(color == nil ? Color(uiColor: .systemBackground) : .black),
                             at: s)
            }
            var arrow = Path()
            arrow.move(to: m)
            arrow.addLine(to: CGPoint(x: m.x + CGFloat(tracker.forward.x) * 22, y: m.y + CGFloat(tracker.forward.y) * 22))
            context.stroke(arrow, with: .color(.blue), lineWidth: 3)
            context.fill(Path(ellipseIn: CGRect(x: m.x - 7, y: m.y - 7, width: 14, height: 14)), with: .color(.blue))
        }
        .background(Color(uiColor: .secondarySystemBackground).opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
    }
}
