// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import AVFoundation
import AVKit
import MiniBookKit
import RemoteDesktopRender
import SwiftUI
import UIKit

/// Puts the session on screen in a Picture in Picture window: by itself when the person goes to
/// another app, or when they ask for it.
///
/// The window shows the session's ``PictureInPictureFeed``. The session model decides what the
/// window being up means for the connection (``SessionModel/pictureInPictureChanged(isActive:)``).
@MainActor
final class PictureInPictureCoordinator: NSObject {
    static let shared = PictureInPictureCoordinator()
    static var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    /// Where a session is brought back on screen.
    weak var sessions: SessionStore?

    private weak var session: SessionModel?
    private var controller: AVPictureInPictureController?
    private var possible: NSKeyValueObservation?
    private var hasAudioSession = false
    /// Leaving the app opens the window.
    private var startsAutomatically = false
    /// The person asked for the window, rather than leaving the app having opened it.
    private var isRequested = false
    private var returnObserver: (any NSObjectProtocol)?
    /// The window has finished opening. Until then the system may ignore being told to close it.
    private var isOpen = false
    private var closesOnceOpen = false

    /// The session's layer is in a window; called again whenever what it depends on changes.
    func update(_ session: SessionModel, startsAutomatically: Bool) {
        guard Self.isSupported else { return }
        if session !== self.session { adopt(session) }
        if startsAutomatically { prepareAudioSession() }
        guard startsAutomatically != self.startsAutomatically else { return }
        self.startsAutomatically = startsAutomatically
        controller?.canStartPictureInPictureAutomaticallyFromInline = startsAutomatically
        controller?.invalidatePlaybackState()
    }

    private func adopt(_ session: SessionModel) {
        if let earlier = self.session {
            controller?.stopPictureInPicture()
            earlier.pictureInPictureChanged(isActive: false)
            earlier.setPictureInPictureAvailable(false)
            earlier.onPictureInPictureRequest = nil
        }
        self.session = session
        startsAutomatically = false
        isRequested = false
        observeReturn()
        let controller = AVPictureInPictureController(
            contentSource: .init(sampleBufferDisplayLayer: session.pictureInPictureFeed.layer, playbackDelegate: self)
        )
        controller.delegate = self
        // A live screen has nothing to skip through.
        controller.requiresLinearPlayback = true
        self.controller = controller
        possible = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self, weak session] controller, _ in
            let isPossible = controller.isPictureInPicturePossible
            // Not within the view update that may have brought this about.
            Task { @MainActor in
                guard let self, let session, session === self.session else { return }
                session.setPictureInPictureAvailable(isPossible)
            }
        }
        session.onPictureInPictureRequest = { [weak self] start in
            guard let self, let controller = self.controller else { return }
            if start {
                self.prepareAudioSession()
                self.isRequested = true
                controller.invalidatePlaybackState()
                controller.startPictureInPicture()
            } else {
                self.close()
            }
        }
    }

    private func close() {
        if !isOpen { closesOnceOpen = true }
        controller?.stopPictureInPicture()
    }

    /// Coming back to the app by its icon leaves the window up, over the session it shows. One that
    /// opened by itself goes by itself, once the app is active: before that the system ignores it.
    private func observeReturn() {
        guard returnObserver == nil else { return }
        returnObserver = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { [weak self] _ in
            // UIApplication posts this on the main thread.
            MainActor.assumeIsolated {
                guard let self, !self.isRequested, self.session?.isPictureInPictureActive == true else { return }
                self.close()
            }
        }
    }

    /// The system offers Picture in Picture only to an app whose audio is for playback. The same
    /// settings as the remote sound's, so other apps' sound goes on (see `AudioPlayer`).
    private func prepareAudioSession() {
        guard !hasAudioSession else { return }
        hasAudioSession = true
        // Activating can take a while, and may be done on any thread.
        Task.detached(priority: .userInitiated) {
            let session = AVAudioSession.sharedInstance()
            do {
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
                try session.setActive(true)
            } catch {
                await MainActor.run { PictureInPictureCoordinator.shared.hasAudioSession = false }
            }
        }
    }
}

extension PictureInPictureCoordinator: @preconcurrency AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        guard controller === self.controller else { return }
        isOpen = false
        closesOnceOpen = false
        session?.pictureInPictureChanged(isActive: true)
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        guard controller === self.controller else { return }
        isOpen = true
        if closesOnceOpen { close() }
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: any Error) {
        guard controller === self.controller else { return }
        isRequested = false
        controller.invalidatePlaybackState()
        session?.pictureInPictureChanged(isActive: false)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        guard controller === self.controller else { return }
        isRequested = false
        isOpen = false
        session?.pictureInPictureChanged(isActive: false)
        // Closing the window pauses it first. The system has to hear that this is over, or it does
        // not start the next one by itself.
        controller.invalidatePlaybackState()
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        if controller === self.controller, let session, sessions?.session(id: session.id) != nil, sessions?.presented !== session {
            sessions?.presented = session
        }
        completionHandler(true)
    }
}

extension PictureInPictureCoordinator: @preconcurrency AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        guard controller === self.controller else { return }
        session?.setPictureInPicturePaused(!playing)
        controller.invalidatePlaybackState()
    }

    /// Without an end, which the window shows as live.
    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
        guard let session else { return true }
        // Content that fills the screen and plays opens the window by itself, whatever
        // `canStartPictureInPictureAutomaticallyFromInline` says. Paused content does not.
        guard startsAutomatically || isRequested || session.isPictureInPictureActive else { return true }
        return session.isPictureInPicturePaused
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    func pictureInPictureController(
        _ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void
    ) {
        completionHandler()
    }
}

/// Holds the layer Picture in Picture takes its content from. Like ``DisplaySurface``, a new
/// instance only moves the layer.
struct PictureInPictureSource: UIViewRepresentable {
    let session: SessionModel
    let startsAutomatically: Bool

    func makeUIView(context: Context) -> SourceView {
        SourceView()
    }

    func updateUIView(_ view: SourceView, context: Context) {
        view.attach(session.pictureInPictureFeed.layer)
        PictureInPictureCoordinator.shared.update(session, startsAutomatically: startsAutomatically)
    }

    final class SourceView: UIView {
        private var displayLayer: CALayer?

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .black
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not used")
        }

        func attach(_ layer: CALayer) {
            guard displayLayer !== layer || layer.superlayer !== self.layer else { return }
            displayLayer = layer
            self.layer.addSublayer(layer)
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if displayLayer?.superlayer === layer { displayLayer?.frame = bounds }
            CATransaction.commit()
        }
    }
}
