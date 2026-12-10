import CoreGraphics

enum VoiceRecordingGesture {
    case cancel, lock

    static let cancelDistance: CGFloat = 150
    static let lockDistance: CGFloat = 110

    static func action(distance: CGSize, releaseVelocity: CGPoint? = nil) -> Self? {
        let left = max(0, -distance.width)
        let up = max(0, -distance.height)
        if let velocity = releaseVelocity {
            let flickLeft = max(0, -velocity.x)
            let flickUp = max(0, -velocity.y)
            if max(flickLeft, flickUp) > 400 { return flickUp >= flickLeft ? .lock : .cancel }
            if left > up && left > 100 { return .cancel }
            if up >= left && up > 60 { return .lock }
        } else {
            if left > cancelDistance && left > up { return .cancel }
            if up >= left && up > lockDistance { return .lock }
        }
        return nil
    }
}
