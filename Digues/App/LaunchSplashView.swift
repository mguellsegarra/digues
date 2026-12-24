import SwiftUI

/// Animated launch splash that hands off seamlessly from `LaunchScreen.storyboard` (matching background),
/// animates the Digues delta mark in, and dissolves smoothly into the ready main screen underneath.
struct LaunchSplashView: View {
    let isReady: Bool
    let onDismissed: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var phase: Phase = .initial
    @State private var markOpacity: Double = 0
    @State private var markScale: CGFloat = 0.90
    @State private var markBlur: CGFloat = 8
    @State private var wordmarkOpacity: Double = 0
    @State private var wordmarkOffset: CGFloat = 6
    @State private var breathing = false
    @State private var entranceComplete = false
    @State private var shouldExit = false
    @State private var backgroundOpacity: Double = 1

    private enum Phase {
        case initial
        case entered
        case exiting
    }

    enum LaunchSplashAction: Equatable {
        case wait
        case startBreathing
        case exit
    }

    nonisolated static func nextAction(
        isReady: Bool,
        entranceComplete: Bool,
        shouldExit: Bool,
        reduceMotion: Bool,
        breathing: Bool
    ) -> LaunchSplashAction {
        guard entranceComplete, !shouldExit else { return .wait }
        if isReady { return .exit }
        return (!reduceMotion && !breathing) ? .startBreathing : .wait
    }

    var body: some View {
        ZStack {
            Image("LaunchBackground")
                .resizable()
                .ignoresSafeArea()
                .opacity(backgroundOpacity)

            deltaMark
                .offset(y: -24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()

            VStack {
                Spacer()
                Text(verbatim: "Digues")
                    .font(DiguesSystemFont.font(size: 17, weight: .semibold))
                    .foregroundStyle(Color("LaunchWordmarkColor"))
                    .opacity(wordmarkOpacity)
                    .offset(y: reduceMotion ? 0 : wordmarkOffset)
                    .padding(.bottom, 12)
            }
        }
        .allowsHitTesting(phase != .exiting)
        .accessibilityHidden(true)
        .task {
            await runEntrance()
        }
        .onChange(of: ExitTrigger(isReady: isReady, entranceComplete: entranceComplete), initial: true) { _, trigger in
            switch Self.nextAction(
                isReady: trigger.isReady,
                entranceComplete: trigger.entranceComplete,
                shouldExit: shouldExit,
                reduceMotion: reduceMotion,
                breathing: breathing
            ) {
            case .wait:
                break
            case .startBreathing:
                withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
                    breathing = true
                }
            case .exit:
                shouldExit = true
            }
        }
        .task(id: shouldExit) {
            guard shouldExit else { return }
            await runExit()
        }
    }

    private struct ExitTrigger: Equatable {
        let isReady: Bool
        let entranceComplete: Bool
    }

    private var deltaMark: some View {
        Image("LaunchMark")
            .resizable()
            .scaledToFit()
            .frame(width: 280, height: 280)
            .scaleEffect(reduceMotion ? 1 : (breathing ? 1.03 : 1.0))
            .scaleEffect(reduceMotion ? 1 : markScale)
            .blur(radius: reduceMotion ? 0 : markBlur)
            .opacity(markOpacity)
    }

    private func runEntrance() async {
        // Let the LaunchScreen.storyboard handoff paint the initial hidden frame cleanly before fading in.
        do { try await Task.sleep(for: .milliseconds(60)) } catch { return }

        if reduceMotion {
            phase = .entered
            withAnimation(.easeInOut(duration: 0.28)) {
                markOpacity = 1
                wordmarkOpacity = 1
            }
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            entranceComplete = true
            return
        }

        phase = .entered
        withAnimation(.easeInOut(duration: 0.52)) {
            markOpacity = 1
        }
        withAnimation(.smooth(duration: 0.64, extraBounce: 0)) {
            markScale = 1.0
            markBlur = 0
        }

        do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
        withAnimation(.easeInOut(duration: 0.42)) {
            wordmarkOpacity = 1
            wordmarkOffset = 0
        }

        do { try await Task.sleep(for: .milliseconds(460)) } catch { return }
        entranceComplete = true
    }

    private func runExit() async {
        // Brief settle beat so the logo rests cleanly and the main hierarchy commits its first ready frame.
        do { try await Task.sleep(for: .milliseconds(80)) } catch { return }

        phase = .exiting

        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.28)) {
                markOpacity = 0
                wordmarkOpacity = 0
            }
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            withAnimation(.easeInOut(duration: 0.28)) {
                backgroundOpacity = 0
            }
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            onDismissed()
            return
        }

        withAnimation(.easeInOut(duration: 0.44)) {
            breathing = false
            markOpacity = 0
            markScale = 1.06
            markBlur = 6
        }
        withAnimation(.easeOut(duration: 0.30)) {
            wordmarkOpacity = 0
            wordmarkOffset = 4
        }

        do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
        withAnimation(.easeInOut(duration: 0.46)) {
            backgroundOpacity = 0
        }

        do { try await Task.sleep(for: .milliseconds(480)) } catch { return }
        onDismissed()
    }
}
