//
//  BallKalmanFilter.swift
//  VideoAnalysisSDK
//
//  篮球用常加速度卡尔曼滤波：篮球是弹道运动，不采用行人场景的匀速模型
//

import Foundation
import CoreGraphics

/// 单轴常加速度卡尔曼滤波（位置 / 速度 / 加速度）
struct BallAxisKalman {
    var position: Double
    var velocity: Double
    var acceleration: Double
    private var covariance: [[Double]]

    init(position: Double, velocity: Double = 0) {
        self.position = position
        self.velocity = velocity
        self.acceleration = 0
        self.covariance = [
            [1e-4, 0, 0],
            [0, 0.25, 0],
            [0, 0, 4.0]
        ]
    }

    mutating func predict(dt: Double, processNoise: Double) {
        guard dt > 0 else { return }
        let dt2 = dt * dt
        let dt3 = dt2 * dt
        let dt4 = dt3 * dt
        let dt5 = dt4 * dt

        position += velocity * dt + 0.5 * acceleration * dt2
        velocity += acceleration * dt

        let transition: [[Double]] = [
            [1, dt, 0.5 * dt2],
            [0, 1, dt],
            [0, 0, 1]
        ]
        covariance = Self.multiply(
            Self.multiply(transition, covariance),
            Self.transpose(transition)
        )

        let noise: [[Double]] = [
            [dt5 / 20, dt4 / 8, dt3 / 6],
            [dt4 / 8, dt3 / 3, dt2 / 2],
            [dt3 / 6, dt2 / 2, dt]
        ]
        for i in 0..<3 {
            for j in 0..<3 {
                covariance[i][j] += processNoise * noise[i][j]
            }
        }
        symmetrize()
    }

    mutating func update(measurement: Double, measurementNoise: Double) {
        let innovationCovariance = covariance[0][0] + measurementNoise
        guard innovationCovariance > 1e-12 else { return }

        let k0 = covariance[0][0] / innovationCovariance
        let k1 = covariance[1][0] / innovationCovariance
        let k2 = covariance[2][0] / innovationCovariance
        let residual = measurement - position

        position += k0 * residual
        velocity += k1 * residual
        acceleration += k2 * residual

        let firstRow = covariance[0]
        for j in 0..<3 {
            covariance[0][j] -= k0 * firstRow[j]
            covariance[1][j] -= k1 * firstRow[j]
            covariance[2][j] -= k2 * firstRow[j]
        }
        symmetrize()
    }

    private mutating func symmetrize() {
        for i in 0..<3 {
            for j in (i + 1)..<3 {
                let value = (covariance[i][j] + covariance[j][i]) * 0.5
                covariance[i][j] = value
                covariance[j][i] = value
            }
        }
    }

    private static func multiply(_ a: [[Double]], _ b: [[Double]]) -> [[Double]] {
        var result = [[Double]](repeating: [Double](repeating: 0, count: 3), count: 3)
        for i in 0..<3 {
            for k in 0..<3 {
                let lhs = a[i][k]
                if lhs == 0 { continue }
                for j in 0..<3 {
                    result[i][j] += lhs * b[k][j]
                }
            }
        }
        return result
    }

    private static func transpose(_ a: [[Double]]) -> [[Double]] {
        var result = [[Double]](repeating: [Double](repeating: 0, count: 3), count: 3)
        for i in 0..<3 {
            for j in 0..<3 {
                result[i][j] = a[j][i]
            }
        }
        return result
    }
}

/// 二维篮球运动滤波：x/y 两轴独立常加速度模型
struct BallKalmanFilter {
    private var xAxis: BallAxisKalman
    private var yAxis: BallAxisKalman
    private(set) var timestamp: TimeInterval
    private let processNoise: Double
    private let measurementNoise: Double

    init(
        center: CGPoint,
        timestamp: TimeInterval,
        processNoise: Double = 6.0,
        measurementNoise: Double = 0.0009
    ) {
        self.xAxis = BallAxisKalman(position: Double(center.x))
        self.yAxis = BallAxisKalman(position: Double(center.y))
        self.timestamp = timestamp
        self.processNoise = processNoise
        self.measurementNoise = measurementNoise
    }

    mutating func predict(to time: TimeInterval) {
        let dt = time - timestamp
        guard dt > 0 else { return }
        xAxis.predict(dt: dt, processNoise: processNoise)
        yAxis.predict(dt: dt, processNoise: processNoise)
        timestamp = time
    }

    mutating func update(center: CGPoint) {
        xAxis.update(measurement: Double(center.x), measurementNoise: measurementNoise)
        yAxis.update(measurement: Double(center.y), measurementNoise: measurementNoise)
    }

    var center: CGPoint {
        CGPoint(x: xAxis.position, y: yAxis.position)
    }

    var velocity: CGPoint {
        CGPoint(x: xAxis.velocity, y: yAxis.velocity)
    }

    /// 观测中心恢复 / 滤波重启
    mutating func reset(center: CGPoint, timestamp: TimeInterval, velocity: CGPoint) {
        xAxis = BallAxisKalman(position: Double(center.x), velocity: Double(velocity.x))
        yAxis = BallAxisKalman(position: Double(center.y), velocity: Double(velocity.y))
        self.timestamp = timestamp
    }
}
