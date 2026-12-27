import Foundation

// MARK: - Speed from power on a bicycle, and back (S1.5, science.md topic 16)
//
// The forces are the ones Martin and co-workers validated against a power meter on the road (Martin et al. 1998,
// J Appl Biomech 14:276-291, doi:10.1123/jab.14.3.276, R2 0.97, standard error 2.7 W): weight on the slope, rolling
// resistance, bearing friction, air resistance and the energy that goes into accelerating. The way they are combined,
// the corner speed and the backward braking pass follow virtual-cyclist (MIT, ATTRIBUTION.md); its own numbers are the
// comparison values in `RideModelTests`.
//
// Three things are NOOP's: the ride is stepped along the distance with an energy balance that cannot oscillate; where
// the rider would fall below walking speed they push the bike; and side wind is read through its component along the
// road only, which is slightly kinder than the original's side-wind term.
//
// Analysis migration required: no

/// How the rider sits. The drag areas are assumptions in the range the aerodynamics literature describes (Debraux et
/// al. 2011, Sports Biomech 10:197-218, doi:10.1080/14763141.2011.592209, reviews the methods; its table of values was
/// not read), except `hoods`, which is virtual-cyclist's default of 0.7 x 0.5 m2.
public enum RidePosition: String, Codable, CaseIterable, Sendable {
    case upright, hoods, drops, aeroBars

    /// Drag area in m2 for a rider of about 75 kg.
    public var dragArea: Double {
        switch self { case .upright: return 0.45; case .hoods: return 0.35; case .drops: return 0.31
        case .aeroBars: return 0.25 }
    }
}

/// What the course is ridden on. `asphalt` is virtual-cyclist's default. `trail` is the measured mean of nine
/// cross-country tyres on typical ground, 0.0219 (Maier et al. 2018, J Sports Sci 36:156-161,
/// doi:10.1080/02640414.2017.1287935). The steps between are assumptions: no field study of gravel was found.
public enum RideSurface: String, Codable, CaseIterable, Sendable {
    case asphalt, roughAsphalt, gravel, trail

    public var rollingResistance: Double {
        switch self { case .asphalt: return 0.004; case .roughAsphalt: return 0.006; case .gravel: return 0.010
        case .trail: return 0.0219 }
    }

    /// Grip for cornering and braking relative to dry asphalt (assumption).
    var grip: Double {
        switch self { case .asphalt: return 1; case .roughAsphalt: return 0.9; case .gravel: return 0.6
        case .trail: return 0.55 }
    }
}

public struct Rider: Codable, Equatable, Hashable, Sendable {
    /// Body weight, kg.
    public var weightKg: Double
    /// Bicycle, bottles, clothes and luggage, kg.
    public var gearKg: Double
    public var position: RidePosition
    public var surface: RideSurface
    /// A measured drag area replaces the one of the position.
    public var measuredDragArea: Double?

    public init(weightKg: Double, gearKg: Double = 10, position: RidePosition = .hoods,
                surface: RideSurface = .asphalt, measuredDragArea: Double? = nil) {
        self.weightKg = weightKg; self.gearKg = gearKg; self.position = position; self.surface = surface
        self.measuredDragArea = measuredDragArea
    }

    public var massKg: Double { min(400, max(30, weightKg)) + min(60, max(0, gearKg)) }

    /// Drag area for this rider. A bigger body has a bigger front: it grows with body mass to the power 0.762 (Heil
    /// 2001, Eur J Appl Physiol 85:358-366, doi:10.1007/s004210100424, body frontal area). Applying it to the drag area
    /// of rider and bicycle together, around 75 kg, is an assumption.
    public var dragArea: Double {
        if let m = measuredDragArea, m > 0.1, m < 1.2 { return m }
        return position.dragArea * pow(min(400, max(30, weightKg)) / 75, 0.762)
    }
}

public enum RideModel {

    static let gravity = 9.80665
    /// Share of the rider's power that reaches the wheel. virtual-cyclist and Martin 1998: 0.976.
    static let drivetrainEfficiency = 0.976
    /// Rotating wheels act like this much extra mass: inertia 0.12 kg m2 at a radius of 0.35 m (virtual-cyclist).
    static let wheelMassKg = 0.12 / (0.35 * 0.35)
    /// Below this the rider gets off and pushes, 3 km/h (assumption).
    public static let pushingSpeed = 3.0 / 3.6
    /// Fastest anyone is let roll downhill, 70 km/h (assumption, below virtual-cyclist's 100).
    static let topSpeed = 70.0 / 3.6
    /// Lean in a corner: 25 degrees (assumption; virtual-cyclist uses 35, a racer's lean).
    static let leanDeg = 25.0
    /// Braking at 0.25 g (assumption; virtual-cyclist uses 0.4 g, close to going over the bars).
    static let braking = 0.25 * gravity

    // MARK: Air

    /// Air density in kg/m3 at a height and temperature: the barometric formula with the standard atmosphere's lapse
    /// rate, then the ideal gas law for dry air, as virtual-cyclist writes it.
    public static func airDensity(elevationM: Double, temperatureC: Double = 15) -> Double {
        let h = min(6_000, max(-500, elevationM)), lapse = 0.0065, t0 = 288.15, gas = 287.05
        let pressure = 101_325 * pow(1 - lapse * h / t0, gravity / (gas * lapse))
        return pressure / (gas * (min(55, max(-40, temperatureC)) + 273.15))
    }

    /// Wind at a rider or runner about 1.5 m above ground as a share of the forecast's 10 m wind. The logarithmic wind
    /// profile over open country with a roughness of 0.1 m gives 0.59; between houses or trees it is less. The
    /// roughness is an assumption.
    public static let windAtBodyHeight = 0.59

    /// Head wind component in m/s (positive against travel) of a wind blowing FROM `fromDeg`, as weather services give
    /// it, for a course heading `bearingDeg`.
    public static func headwind(speedMps: Double, fromDeg: Double, bearingDeg: Double) -> Double {
        max(0, speedMps) * windAtBodyHeight * cos((fromDeg - bearingDeg) * .pi / 180)
    }

    // MARK: Forces

    /// The rider's power in watts needed to hold a speed. Negative means they have to brake.
    public static func power(speedMps v: Double, gradient: Double, rider: Rider, airDensity rho: Double = 1.225,
                             headwindMps w: Double = 0) -> Double {
        resistance(v, gradient: gradient, rider: rider, rho: rho, wind: w) * v / drivetrainEfficiency
    }

    /// Force against travel in newtons at the wheel.
    static func resistance(_ v: Double, gradient: Double, rider: Rider, rho: Double, wind w: Double) -> Double {
        let angle = atan(gradient), air = v + w
        let weight = rider.massKg * gravity
        return weight * sin(angle)
            + weight * cos(angle) * rider.surface.rollingResistance
            + (91 + 8.7 * v) / 1000
            + 0.5 * rho * rider.dragArea * air * abs(air)
    }

    /// The steady speed a power gives, 0 when the power cannot move the rider (zero power on the flat or uphill), and
    /// the coasting speed downhill. nil for a power that is not a number or below zero.
    public static func speed(powerW: Double, gradient: Double, rider: Rider, airDensity rho: Double = 1.225,
                             headwindMps w: Double = 0) -> Double? {
        guard powerW.isFinite, powerW >= 0, gradient.isFinite else { return nil }
        // Required power minus given power is below zero until the steady speed and above it afterwards. A tail wind or
        // a descent makes it dip first, so the search looks for the last sign change from the top.
        func surplus(_ v: Double) -> Double {
            powerW - power(speedMps: v, gradient: gradient, rider: rider, airDensity: rho, headwindMps: w)
        }
        var hi = 60.0, lo = 0.0
        guard surplus(hi) < 0 else { return hi }
        var probe = hi
        while probe > 0.05, surplus(probe) < 0 { hi = probe; probe *= 0.9 }
        if probe <= 0.05 { return 0 }
        lo = probe
        for _ in 0..<40 {
            let mid = (lo + hi) / 2
            if surplus(mid) >= 0 { lo = mid } else { hi = mid }
        }
        return lo
    }

    /// The inverse for a climb: the average power that takes the rider up in a given time.
    public static func power(forSeconds t: Double, over climb: CourseClimb, rider: Rider,
                             temperatureC: Double = 15) -> Double? {
        guard t > 0, climb.lengthM > 0 else { return nil }
        return power(speedMps: climb.lengthM / t, gradient: climb.gradient, rider: rider,
                     airDensity: airDensity(elevationM: climb.topElevationM - climb.gainM / 2,
                                            temperatureC: temperatureC))
    }

    // MARK: A whole course

    public struct Ride: Codable, Equatable, Sendable {
        /// Seconds from the start at every sample of the course, stops excluded.
        public var elapsedS: [Double]
        public var movingS: Double
        /// Metres on which the power was too low to ride and the bike is pushed.
        public var pushedM: Double

        public func seconds(from a: Int, to b: Int) -> Double { elapsedS[b] - elapsedS[a] }
    }

    /// Rides a course. `power` gives the rider's watts at a sample, `wind` the head wind there. Returns nil when the
    /// course has no elevation (a flat guess would be wrong and nobody would see it) or the power is 0 or less
    /// everywhere.
    public static func ride(_ route: CourseRoute, rider: Rider, temperatureC: Double = 15, wetRoad: Bool = false,
                            wind: (Int) -> Double = { _ in 0 }, power: (Int) -> Double) -> Ride? {
        guard route.hasElevation, route.samples.count > 1 else { return nil }
        let s = route.samples, n = s.count
        let watts = (0..<n).map { i -> Double in let p = power(i); return p.isFinite ? max(0, p) : 0 }
        guard watts.contains(where: { $0 > 0 }) else { return nil }
        let limit = speedLimits(route, grip: rider.surface.grip * (wetRoad ? 0.7 : 1))
        let inertia = rider.massKg + wheelMassKg

        var elapsed = [0.0], pushed = 0.0
        elapsed.reserveCapacity(n)
        var v = pushingSpeed
        for i in 0..<(n - 1) {
            let ds = s[i + 1].distanceM - s[i].distanceM
            let rho = airDensity(elevationM: s[i].elevationM, temperatureC: temperatureC), w = wind(i)
            let g = s[i].gradient, drive = watts[i] * drivetrainEfficiency
            // Energy over the step: kinetic energy gained = (drive / speed - resistance) * distance, both read at the
            // mean speed of the step. The left side rises with the new speed and the right side falls, so there is one
            // answer and the step cannot overshoot, however long it is.
            func excess(_ next: Double) -> Double {
                let mean = max(0.3, (v + next) / 2)
                return (drive / mean - resistance(mean, gradient: g, rider: rider, rho: rho, wind: w)) * ds
                    - 0.5 * inertia * (next * next - v * v)
            }
            var lo = 0.0, hi = topSpeed
            if excess(hi) >= 0 { lo = hi } else {
                for _ in 0..<22 { let mid = (lo + hi) / 2; if excess(mid) >= 0 { lo = mid } else { hi = mid } }
            }
            var next = min(lo, limit[i + 1])
            if next < pushingSpeed {
                next = pushingSpeed
                if v <= pushingSpeed { pushed += ds }
            }
            elapsed.append(elapsed[i] + ds / ((v + next) / 2))
            v = next
        }
        return Ride(elapsedS: elapsed, movingS: elapsed[n - 1], pushedM: pushed)
    }

    /// The fastest safe speed at each sample: v = sqrt(g r tan(lean)) in a corner, then a backward pass that starts
    /// braking early enough, v0 = sqrt(v1^2 + 2 a d) (both as in virtual-cyclist).
    static func speedLimits(_ route: CourseRoute, grip: Double) -> [Double] {
        let s = route.samples
        let corner = gravity * tan(leanDeg * .pi / 180) * grip
        var out = [Double](repeating: topSpeed, count: s.count)
        for i in 1..<max(1, s.count - 1) {
            let turn = abs(CourseGeo.wrappedDegrees(s[i + 1].bearingDeg - s[i - 1].bearingDeg)) * .pi / 180
            guard turn > 0.05 else { continue }
            // Samples are 25 m apart or more, so a hairpin is never seen tighter than its 10 m.
            let radius = max(10, (s[i + 1].distanceM - s[i - 1].distanceM) / 2 / turn)
            out[i] = min(topSpeed, (corner * radius).squareRoot())
        }
        for i in stride(from: s.count - 2, through: 0, by: -1) {
            let reach = (out[i + 1] * out[i + 1]
                + 2 * braking * grip * (s[i + 1].distanceM - s[i].distanceM)).squareRoot()
            out[i] = min(out[i], reach)
        }
        return out
    }
}
