// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE

import SwiftUI
import UIKit

/// Haptic feedback for share selection, send, completion, and errors.
@MainActor
enum ShareHaptics {
    /// Must match `DiguesHaptics.enabledKey` and `NotificationPreferences.store`.
    private static let store = UserDefaults(suiteName: "group.dev.ondori.Digues") ?? .standard
    private static let enabledKey = "hapticFeedbackEnabled"
    private static var isEnabled: Bool { store.object(forKey: enabledKey) as? Bool ?? true }

    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let lightImpactGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let notificationGenerator = UINotificationFeedbackGenerator()

    static func selection() {
        guard isEnabled else { return }
        selectionGenerator.selectionChanged()
    }

    static func prepareForSend() {
        guard isEnabled else { return }
        lightImpactGenerator.prepare()
        notificationGenerator.prepare()
    }

    static func sendTap() {
        guard isEnabled else { return }
        lightImpactGenerator.impactOccurred()
    }

    static func success() {
        guard isEnabled else { return }
        notificationGenerator.notificationOccurred(.success)
    }

    static func error() {
        guard isEnabled else { return }
        notificationGenerator.notificationOccurred(.error)
    }
}

/// Full-sheet sending and upload progress view shown in place of the chat grid once Send is tapped.
struct ShareSendingView: View {
    let targetProgress: Double
    let displaysProgress: Bool
    let isCompleted: Bool
    let onDonePresented: () -> Void

    @State private var displayProgress: Double = 0
    @State private var latestTarget: Double = 0
    @State private var latestCompleted = false
    @State private var isDone = false
    @State private var checkmarkProgress: CGFloat = 0
    @State private var isSpinning = false
    @State private var randomCompletionStart: Double = .random(in: 0.94...0.97)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            progressRing
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)

            statusLabel
                .padding(.top, 20)

            if displaysProgress {
                progressBar
                    .padding(.top, 25)
                    .padding(.horizontal, 24)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.keyboard)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityStatusLabel)
        .accessibilityAddTraits(isDone ? [] : .updatesFrequently)
        .onAppear {
            latestTarget = targetProgress
            latestCompleted = isCompleted
            if isCompleted, !displaysProgress || reduceMotion {
                if displaysProgress { displayProgress = 1.0 }
                presentDone()
            }
            if !reduceMotion && !isDone {
                isSpinning = true
            }
        }
        .task(id: displaysProgress) {
            guard displaysProgress else { return }
            let clock = ContinuousClock()
            var lastTick = clock.now
            while !Task.isCancelled {
                do { try await clock.sleep(for: .milliseconds(16)) } catch { return }
                let now = clock.now
                let dt = now - lastTick
                lastTick = now
                let frames = max(
                    0.5, min(3.0, Double(dt.components.seconds) * 60.0 + Double(dt.components.attoseconds) * 60.0 / 1e18))
                advanceProgress(frames: frames)
                if isDone && displayProgress >= 1.0 { return }
            }
        }
        .onChange(of: targetProgress) { _, newValue in
            latestTarget = newValue
        }
        .onChange(of: isCompleted) { _, completed in
            latestCompleted = completed
            guard completed else { return }
            if !displaysProgress {
                presentDone()
            } else if reduceMotion {
                displayProgress = 1.0
                presentDone()
            }
        }
    }

    private var accessibilityStatusLabel: Text {
        if isDone { return Text("Done") }
        if displaysProgress { return Text("Uploading • \(Int(displayProgress * 100))%") }
        return Text("Sending")
    }

    @ViewBuilder
    private var progressRing: some View {
        if reduceMotion && !displaysProgress && !isDone {
            ProgressView().controlSize(.large)
        } else {
            ZStack {
                Circle()
                    .stroke(Color.digues.opacity(0.18), lineWidth: 3)

                Circle()
                    .trim(from: 0, to: ringTrimEnd)
                    .stroke(Color.digues, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(isDone ? -90 : (isSpinning ? 270 : -90)))
                    .animation(
                        isDone
                            ? .easeInOut(duration: 0.22)
                            : (isSpinning ? .linear(duration: 1.05).repeatForever(autoreverses: false) : .default),
                        value: isDone ? 1 : (isSpinning ? 2 : 0)
                    )

                if isDone {
                    ShareCheckmarkShape(progress: checkmarkProgress)
                        .stroke(Color.digues, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                        .frame(width: 44, height: 44)
                        .scaleEffect(checkmarkProgress > 0 ? 1.0 : 0.7)
                        .opacity(checkmarkProgress > 0 ? 1.0 : 0.0)
                        .animation(.easeOut(duration: 0.2), value: checkmarkProgress > 0)
                } else if displaysProgress {
                    Image(systemName: "arrow.up")
                        .font(.title2.weight(.semibold))
                        .dynamicTypeSize(.large)
                        .foregroundStyle(Color.digues)
                        .transition(.scale(scale: 0.7).combined(with: .opacity))
                }
            }
        }
    }

    private var ringTrimEnd: CGFloat {
        if isDone { return 1.0 }
        if displaysProgress { return max(0.12, CGFloat(displayProgress)) }
        return 0.28
    }

    private var statusLabel: some View {
        ZStack {
            if isDone {
                Text("Done")
                    .id("done")
                    .transition(textTransition)
            } else if displaysProgress {
                Text("Uploading • \(Int(displayProgress * 100))%")
                    .id("uploading")
                    .transition(textTransition)
            } else {
                Text("Sending")
                    .id("sending")
                    .transition(textTransition)
            }
        }
        .font(.headline)
        .monospacedDigit()
        .foregroundStyle(.primary)
        .multilineTextAlignment(.center)
        .frame(minHeight: 24)
        .animation(.easeInOut(duration: 0.25), value: isDone)
    }

    private var textTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .offset(y: 20).combined(with: .opacity),
            removal: .offset(y: -20).combined(with: .opacity)
        )
    }

    private var progressBar: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.digues.opacity(0.2))
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.digues)
                    .frame(width: max(0, min(geometry.size.width, geometry.size.width * displayProgress)))
            }
        }
        .frame(height: 6)
    }

    private func advanceProgress(frames: Double) {
        let desired = latestCompleted ? 1.0 : min(1.0, max(0.0, latestTarget)) * randomCompletionStart
        guard desired > displayProgress else {
            if latestCompleted && displayProgress >= 1.0 && !isDone {
                presentDone()
            }
            return
        }
        let stepPerFrame = latestCompleted ? 0.025 : 0.005
        let next = min(desired, displayProgress + stepPerFrame * frames)
        displayProgress = min(1.0, next)
        if displayProgress >= 1.0 && latestCompleted && !isDone {
            presentDone()
        }
    }

    private func presentDone() {
        guard !isDone else { return }
        isDone = true
        isSpinning = false
        onDonePresented()
        AccessibilityNotification.Announcement(String(localized: "Done")).post()
        if reduceMotion {
            checkmarkProgress = 1.0
        } else {
            withAnimation(.linear(duration: 0.25)) {
                checkmarkProgress = 1.0
            }
        }
    }
}

/// Two-segment checkmark matching upstream RadialCheckContentNode's geometry and 1/3 -> 2/3 stroke timing.
private struct ShareCheckmarkShape: Shape {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard progress > 0 else { return path }

        let diameter = min(rect.width, rect.height)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let factor = max(0.3, diameter / 50.0)

        let start = CGPoint(x: center.x - 10.0 * factor, y: center.y + 1.0 * factor)
        let p1 = CGPoint(x: 7.0 * factor, y: 7.0 * factor)
        let p2 = CGPoint(x: 13.0 * factor, y: -15.0 * factor)

        let firstSegment = max(0.0, min(1.0, progress * 3.0))
        if firstSegment < 1.0 {
            path.move(to: start)
            path.addLine(to: CGPoint(x: start.x + p1.x * firstSegment, y: start.y + p1.y * firstSegment))
        } else {
            let secondSegment = max(0.0, min(1.0, (progress - 0.33) * 1.5))
            let mid = CGPoint(x: start.x + p1.x, y: start.y + p1.y)
            path.move(to: start)
            path.addLine(to: mid)
            path.addLine(to: CGPoint(x: mid.x + p2.x * secondSegment, y: mid.y + p2.y * secondSegment))
        }
        return path
    }
}
