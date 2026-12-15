/*
 MenuBarRunnerLayer.swift
 PacePupMenuBar

 Adapted from RunCatNeo's CAKeyframeAnimation layer approach
 (Copyright 2026 Kyome22 / Takuto Nakamura, Apache License 2.0)
 and extended with PacePup color/fever/template sprite variant switching.
 */

import AppKit
import QuartzCore

public final class MenuBarRunnerLayer: CALayer, @unchecked Sendable {
    private let maskLayer = CALayer()
    private let keyframeAnimation = CAKeyframeAnimation(keyPath: "contents")
    private var currentIsTemplate = false

    public override init() {
        super.init()
        contentsGravity = .resizeAspect
        masksToBounds = false
        contentsScale = 2.0
        maskLayer.contentsGravity = .resizeAspect
        maskLayer.contentsScale = 2.0

        keyframeAnimation.calculationMode = .discrete
        keyframeAnimation.repeatCount = .infinity
        keyframeAnimation.isRemovedOnCompletion = false
    }

    public override init(layer: Any) {
        super.init(layer: layer)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func configureFrames(
        _ cgFrames: [CGImage],
        isTemplate: Bool,
        tintColor: CGColor,
        in targetFrame: CGRect
    ) {
        guard !cgFrames.isEmpty else { return }
        let preservedSpeed: Float = currentIsTemplate ? maskLayer.speed : speed
        currentIsTemplate = isTemplate

        keyframeAnimation.values = cgFrames
        keyframeAnimation.duration = max(0.25, Double(cgFrames.count) / 2.2)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        removeAllAnimations()
        maskLayer.removeAllAnimations()

        frame = targetFrame
        maskLayer.frame = CGRect(origin: .zero, size: targetFrame.size)

        if isTemplate {
            contents = nil
            timeOffset = 0
            beginTime = 0
            speed = 1.0
            backgroundColor = tintColor
            mask = maskLayer
            maskLayer.speed = max(0.3, preservedSpeed)
            maskLayer.add(keyframeAnimation, forKey: "pacepup.running")
        } else {
            mask = nil
            backgroundColor = nil
            speed = max(0.3, preservedSpeed)
            add(keyframeAnimation, forKey: "pacepup.running")
        }
        CATransaction.commit()
    }

    public func updateTintColor(_ tintColor: CGColor) {
        guard currentIsTemplate else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backgroundColor = tintColor
        CATransaction.commit()
    }

    public func updateSpeed(_ newSpeed: Float) {
        let clamped = max(0.25, min(14.0, newSpeed))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let now = CACurrentMediaTime()
        if currentIsTemplate {
            maskLayer.timeOffset = maskLayer.convertTime(now, from: nil)
            maskLayer.beginTime = now
            maskLayer.speed = clamped
        } else {
            timeOffset = convertTime(now, from: nil)
            beginTime = now
            speed = clamped
        }
        CATransaction.commit()
    }
}
