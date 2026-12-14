import SwiftUI
@preconcurrency import WebRTC

/// The call in its own window: the peer's video, or its avatar and name, the own camera in a corner and the controls.
struct CallScreen: View {
    let manager: CallManager
    let call: Call
    @State private var keyComparison: MessageKeyComparisonAlert?
    @State private var keyComparisonTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let track = remoteVideo {
                VideoView(track: track, mirrored: false).ignoresSafeArea()
            } else {
                peer
            }
            VStack(spacing: 0) {
                if let connection = call.connection, connection.isCameraOn, let track = connection.localVideo {
                    VideoView(track: track, mirrored: true)
                        .frame(width: 110, height: 150)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                }
                Spacer(minLength: 0)
                controls.padding(.bottom, 24)
            }
        }
        .environment(\.colorScheme, .dark)
        .statusBarHidden(remoteVideo != nil)
        .compareMessageKeysAlert($keyComparison)
        .onDisappear { keyComparisonTask?.cancel() }
    }

    private var remoteVideo: RTCVideoTrack? {
        guard call.phase == .active, let connection = call.connection, connection.remoteVideoEnabled else { return nil }
        return connection.remoteVideo
    }

    private var peer: some View {
        VStack(spacing: 12) {
            AvatarView(
                id: call.chatId, name: call.name,
                image: call.avatarPath.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 360) }, size: 120)
            Text(call.name)
                .font(DiguesTypography.callName)
                .lineLimit(1)
            status
                .font(DiguesTypography.callStatus)
                .foregroundStyle(.secondary)
            if let profile = call.profile {
                Text(verbatim: profile)
                    .font(DiguesTypography.callStatus)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, 96)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var status: some View {
        switch call.phase {
        case .ringing where call.direction == .incoming:
            Text(call.hasVideo ? "Incoming video call" : "Incoming call")
        case .ringing:
            Text("Ringing…")
        case .connecting:
            Text("Connecting…")
        case .active:
            TimelineView(.periodic(from: call.connectedAt ?? .now, by: 1)) { context in
                Text(BubbleFormat.duration(seconds: context.date.timeIntervalSince(call.connectedAt ?? context.date)))
            }
        }
    }

    @ViewBuilder private var controls: some View {
        if call.direction == .incoming, call.phase == .ringing {
            HStack {
                CallButton(title: "Decline", icon: "phone.down.fill", fill: .red) { manager.end() }
                Spacer()
                CallButton(title: "Answer", icon: call.hasVideo ? "video.fill" : "phone.fill", fill: .green) {
                    manager.answer()
                }
            }
            .padding(.horizontal, 48)
        } else {
            let connection = call.connection
            let microphone = connection?.isMicrophoneOn ?? true
            let camera = connection?.isCameraOn ?? false
            VStack(spacing: 18) {
                HStack(alignment: .top, spacing: 0) {
                    CallButton(title: "Speaker", icon: "speaker.wave.2.fill", isOn: call.isSpeakerOn) {
                        manager.setSpeaker(!call.isSpeakerOn)
                    }
                    .frame(maxWidth: .infinity)
                    CallButton(title: "Video", icon: camera ? "video.fill" : "video.slash.fill", isOn: camera) {
                        connection?.setCamera(!camera)
                    }
                    .frame(maxWidth: .infinity)
                    .disabled(connection == nil)
                    if camera {
                        CallButton(title: "Flip", icon: "camera.rotate.fill") { connection?.flipCamera() }
                            .frame(maxWidth: .infinity)
                    }
                    CallButton(title: "Mute", icon: microphone ? "mic.fill" : "mic.slash.fill", isOn: !microphone) {
                        manager.setMicrophone(!microphone)
                    }
                    .frame(maxWidth: .infinity)
                    .disabled(connection == nil)
                    CallButton(title: "End", icon: "phone.down.fill", fill: .red) { manager.end() }
                        .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 8)
                Button("Compare Message Keys") {
                    guard keyComparisonTask == nil else { return }
                    keyComparisonTask = Task {
                        defer { keyComparisonTask = nil }
                        let result = await manager.loadMessageKeyComparison(for: call)
                        guard !Task.isCancelled else { return }
                        keyComparison = MessageKeyComparisonAlert(result)
                    }
                }
                .font(DiguesTypography.compactButton)
                .foregroundStyle(.white.opacity(0.85))
                .buttonStyle(.pressDim)
                .opacity(call.phase == .active ? 1 : 0)
                .disabled(call.phase != .active)
            }
        }
    }
}

/// A 64pt round button with its label under it; `isOn` turns it white.
private struct CallButton: View {
    let title: LocalizedStringKey
    let icon: String
    var fill: Color?
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(isOn ? .black : .white)
                    .frame(width: 64, height: 64)
                    .background(fill ?? (isOn ? .white : .white.opacity(0.18)), in: Circle())
                Text(title)
                    .font(DiguesTypography.callButtonLabel)
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.pressDim)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Draws a WebRTC video track; the own camera is mirrored, like a mirror.
private struct VideoView: UIViewRepresentable {
    let track: RTCVideoTrack
    let mirrored: Bool

    func makeUIView(context: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView(frame: .zero)
        view.videoContentMode = .scaleAspectFill
        view.clipsToBounds = true
        if mirrored { view.transform = CGAffineTransform(scaleX: -1, y: 1) }
        track.add(view)
        context.coordinator.track = track
        return view
    }

    func updateUIView(_ view: RTCMTLVideoView, context: Context) {
        guard context.coordinator.track !== track else { return }
        context.coordinator.track?.remove(view)
        track.add(view)
        context.coordinator.track = track
    }

    static func dismantleUIView(_ view: RTCMTLVideoView, coordinator: Coordinator) {
        coordinator.track?.remove(view)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var track: RTCVideoTrack?
    }
}
