import SwiftUI

/// Animated launch splash that hands off seamlessly from `LaunchScreen.storyboard` (matching background),
/// animates the Digues delta mark in, and dissolves smoothly into the ready main screen underneath.
struct LaunchSplashView: View {
    let isReady: Bool
    let onDismissed: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var phase: Phase = .initial
    @State private var wordmarkVisible = false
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
                    .offset(y: wordmarkOffset)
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
            .scaleEffect(markScale)
            .rotationEffect(markRotation)
            .blur(radius: markBlur)
            .opacity(markOpacity)
    }

    private var markScale: CGFloat {
        if reduceMotion { return 1 }
        return switch phase {
        case .initial: 0.78
        case .entered: breathing ? 1.035 : 1.0
        case .exiting: 1.18
        }
    }

    private var markRotation: Angle {
        if reduceMotion { return .zero }
        return switch phase {
        case .initial: .degrees(-6)
        case .entered, .exiting: .zero
        }
    }

    private var markBlur: CGFloat {
        if reduceMotion { return 0 }
        return switch phase {
        case .initial: 10
        case .entered: 0
        case .exiting: 10
        }
    }

    private var markOpacity: Double {
        switch phase {
        case .initial: 0
        case .entered: 1
        case .exiting: 0
        }
    }

    private var wordmarkOpacity: Double {
        switch phase {
        case .initial: 0
        case .entered: wordmarkVisible ? 1 : 0
        case .exiting: 0
        }
    }

    private var wordmarkOffset: CGFloat {
        if reduceMotion { return 0 }
        return switch phase {
        case .initial: 8
        case .entered: wordmarkVisible ? 0 : 8
        case .exiting: 6
        }
    }

    private func runEntrance() async {
        // Yield a frame so initial state paints cleanly on handoff from LaunchScreen.storyboard.
        do { try await Task.sleep(for: .milliseconds(20)) } catch { return }

        if reduceMotion {
            withAnimation(.easeOut(duration: 0.18)) {
                phase = .entered
                wordmarkVisible = true
            }
            do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
            entranceComplete = true
            return
        }

        withAnimation(.spring(duration: 0.56, bounce: 0.24)) {
            phase = .entered
        }

        do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
        withAnimation(.easeOut(duration: 0.34)) {
            wordmarkVisible = true
        }

        do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
        entranceComplete = true
    }

    private func runExit() async {
        // Let the underlying UIKit/SwiftUI hierarchy commit its first ready frame before revealing it.
        do { try await Task.sleep(for: .milliseconds(45)) } catch { return }

        if reduceMotion {
            withAnimation(.easeOut(duration: 0.24)) {
                phase = .exiting
                backgroundOpacity = 0
            }
            do { try await Task.sleep(for: .milliseconds(260)) } catch { return }
            onDismissed()
            return
        }

        withAnimation(.easeInOut(duration: 0.38)) {
            breathing = false
            phase = .exiting
        }
        withAnimation(.easeInOut(duration: 0.42)) {
            backgroundOpacity = 0
        }

        do { try await Task.sleep(for: .milliseconds(440)) } catch { return }
        onDismissed()
    }
}
