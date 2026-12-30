use crate::geometry::Point;

/// Single-axis constant-acceleration Kalman filter (position / velocity / acceleration).
#[derive(Debug, Clone)]
pub struct BallAxisKalman {
    pub position: f64,
    pub velocity: f64,
    pub acceleration: f64,
    covariance: [[f64; 3]; 3],
}

impl BallAxisKalman {
    pub fn new(position: f64, velocity: f64) -> Self {
        Self {
            position,
            velocity,
            acceleration: 0.0,
            covariance: [[1e-4, 0.0, 0.0], [0.0, 0.25, 0.0], [0.0, 0.0, 4.0]],
        }
    }

    pub fn predict(&mut self, dt: f64, process_noise: f64) {
        if dt <= 0.0 {
            return;
        }
        let dt2 = dt * dt;
        let dt3 = dt2 * dt;
        let dt4 = dt3 * dt;
        let dt5 = dt4 * dt;

        self.position += self.velocity * dt + 0.5 * self.acceleration * dt2;
        self.velocity += self.acceleration * dt;

        let transition = [[1.0, dt, 0.5 * dt2], [0.0, 1.0, dt], [0.0, 0.0, 1.0]];
        self.covariance = Self::multiply(
            &Self::multiply(&transition, &self.covariance),
            &Self::transpose(&transition),
        );

        let noise = [
            [dt5 / 20.0, dt4 / 8.0, dt3 / 6.0],
            [dt4 / 8.0, dt3 / 3.0, dt2 / 2.0],
            [dt3 / 6.0, dt2 / 2.0, dt],
        ];
        for i in 0..3 {
            for j in 0..3 {
                self.covariance[i][j] += process_noise * noise[i][j];
            }
        }
        self.symmetrize();
    }

    pub fn update(&mut self, measurement: f64, measurement_noise: f64) {
        let innovation_covariance = self.covariance[0][0] + measurement_noise;
        if innovation_covariance <= 1e-12 {
            return;
        }

        let k0 = self.covariance[0][0] / innovation_covariance;
        let k1 = self.covariance[1][0] / innovation_covariance;
        let k2 = self.covariance[2][0] / innovation_covariance;
        let residual = measurement - self.position;

        self.position += k0 * residual;
        self.velocity += k1 * residual;
        self.acceleration += k2 * residual;

        let first_row = self.covariance[0];
        for j in 0..3 {
            self.covariance[0][j] -= k0 * first_row[j];
            self.covariance[1][j] -= k1 * first_row[j];
            self.covariance[2][j] -= k2 * first_row[j];
        }
        self.symmetrize();
    }

    fn symmetrize(&mut self) {
        for i in 0..3 {
            for j in (i + 1)..3 {
                let value = (self.covariance[i][j] + self.covariance[j][i]) * 0.5;
                self.covariance[i][j] = value;
                self.covariance[j][i] = value;
            }
        }
    }

    fn multiply(a: &[[f64; 3]; 3], b: &[[f64; 3]; 3]) -> [[f64; 3]; 3] {
        let mut result = [[0.0; 3]; 3];
        for i in 0..3 {
            for k in 0..3 {
                let lhs = a[i][k];
                if lhs == 0.0 {
                    continue;
                }
                for j in 0..3 {
                    result[i][j] += lhs * b[k][j];
                }
            }
        }
        result
    }

    fn transpose(a: &[[f64; 3]; 3]) -> [[f64; 3]; 3] {
        let mut result = [[0.0; 3]; 3];
        for i in 0..3 {
            for j in 0..3 {
                result[i][j] = a[j][i];
            }
        }
        result
    }
}

/// 2D basketball motion Kalman filter with independent x/y constant-acceleration models.
#[derive(Debug, Clone)]
pub struct BallKalmanFilter {
    x_axis: BallAxisKalman,
    y_axis: BallAxisKalman,
    timestamp: f64,
    process_noise: f64,
    measurement_noise: f64,
}

impl BallKalmanFilter {
    pub const DEFAULT_PROCESS_NOISE: f64 = 6.0;
    pub const DEFAULT_MEASUREMENT_NOISE: f64 = 0.0009;

    pub fn new(center: Point, timestamp: f64) -> Self {
        Self::with_noise(
            center,
            timestamp,
            Self::DEFAULT_PROCESS_NOISE,
            Self::DEFAULT_MEASUREMENT_NOISE,
        )
    }

    pub fn with_noise(
        center: Point,
        timestamp: f64,
        process_noise: f64,
        measurement_noise: f64,
    ) -> Self {
        Self {
            x_axis: BallAxisKalman::new(center.x, 0.0),
            y_axis: BallAxisKalman::new(center.y, 0.0),
            timestamp,
            process_noise,
            measurement_noise,
        }
    }

    pub fn timestamp(&self) -> f64 {
        self.timestamp
    }

    pub fn predict(&mut self, to_time: f64) {
        let dt = to_time - self.timestamp;
        if dt <= 0.0 {
            return;
        }
        self.x_axis.predict(dt, self.process_noise);
        self.y_axis.predict(dt, self.process_noise);
        self.timestamp = to_time;
    }

    pub fn update(&mut self, center: Point) {
        self.x_axis.update(center.x, self.measurement_noise);
        self.y_axis.update(center.y, self.measurement_noise);
    }

    pub fn center(&self) -> Point {
        Point::new(self.x_axis.position, self.y_axis.position)
    }

    pub fn velocity(&self) -> Point {
        Point::new(self.x_axis.velocity, self.y_axis.velocity)
    }

    pub fn acceleration(&self) -> Point {
        Point::new(self.x_axis.acceleration, self.y_axis.acceleration)
    }

    /// Observation-centric recovery / filter restart.
    pub fn reset(&mut self, center: Point, timestamp: f64, velocity: Point) {
        self.x_axis = BallAxisKalman::new(center.x, velocity.x);
        self.y_axis = BallAxisKalman::new(center.y, velocity.y);
        self.timestamp = timestamp;
    }
}
