from __future__ import annotations


def _matmul(a: list[list[float]], b: list[list[float]]) -> list[list[float]]:
    return [
        [sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)]
        for i in range(3)
    ]


def _transpose(a: list[list[float]]) -> list[list[float]]:
    return [[a[j][i] for j in range(3)] for i in range(3)]


class BallAxisKalman:
    def __init__(self, position: float, velocity: float = 0.0) -> None:
        self.position = position
        self.velocity = velocity
        self.acceleration = 0.0
        self.covariance = [
            [1e-4, 0.0, 0.0],
            [0.0, 0.25, 0.0],
            [0.0, 0.0, 4.0],
        ]

    def predict(self, dt: float, process_noise: float) -> None:
        if dt <= 0:
            return
        dt2 = dt * dt
        dt3 = dt2 * dt
        dt4 = dt3 * dt
        dt5 = dt4 * dt
        self.position += self.velocity * dt + 0.5 * self.acceleration * dt2
        self.velocity += self.acceleration * dt
        transition = [
            [1.0, dt, 0.5 * dt2],
            [0.0, 1.0, dt],
            [0.0, 0.0, 1.0],
        ]
        self.covariance = _matmul(_matmul(transition, self.covariance), _transpose(transition))
        noise = [
            [dt5 / 20, dt4 / 8, dt3 / 6],
            [dt4 / 8, dt3 / 3, dt2 / 2],
            [dt3 / 6, dt2 / 2, dt],
        ]
        for i in range(3):
            for j in range(3):
                self.covariance[i][j] += process_noise * noise[i][j]
        self._symmetrize()

    def update(self, measurement: float, measurement_noise: float) -> None:
        innovation = self.covariance[0][0] + measurement_noise
        if innovation <= 1e-12:
            return
        k0 = self.covariance[0][0] / innovation
        k1 = self.covariance[1][0] / innovation
        k2 = self.covariance[2][0] / innovation
        residual = measurement - self.position
        self.position += k0 * residual
        self.velocity += k1 * residual
        self.acceleration += k2 * residual
        first_row = list(self.covariance[0])
        for j in range(3):
            self.covariance[0][j] -= k0 * first_row[j]
            self.covariance[1][j] -= k1 * first_row[j]
            self.covariance[2][j] -= k2 * first_row[j]
        self._symmetrize()

    def _symmetrize(self) -> None:
        for i in range(3):
            for j in range(i + 1, 3):
                value = (self.covariance[i][j] + self.covariance[j][i]) * 0.5
                self.covariance[i][j] = value
                self.covariance[j][i] = value


class BallKalmanFilter:
    def __init__(
        self,
        center: tuple[float, float],
        timestamp: float,
        process_noise: float = 6.0,
        measurement_noise: float = 0.0009,
    ) -> None:
        self._x = BallAxisKalman(center[0])
        self._y = BallAxisKalman(center[1])
        self.timestamp = timestamp
        self._process_noise = process_noise
        self._measurement_noise = measurement_noise

    def predict(self, to: float) -> None:
        dt = to - self.timestamp
        if dt <= 0:
            return
        self._x.predict(dt, self._process_noise)
        self._y.predict(dt, self._process_noise)
        self.timestamp = to

    def update(self, center: tuple[float, float]) -> None:
        self._x.update(center[0], self._measurement_noise)
        self._y.update(center[1], self._measurement_noise)

    @property
    def center(self) -> tuple[float, float]:
        return (self._x.position, self._y.position)

    @property
    def velocity(self) -> tuple[float, float]:
        return (self._x.velocity, self._y.velocity)

    def reset(
        self,
        center: tuple[float, float],
        timestamp: float,
        velocity: tuple[float, float],
    ) -> None:
        self._x = BallAxisKalman(center[0], velocity[0])
        self._y = BallAxisKalman(center[1], velocity[1])
        self.timestamp = timestamp
