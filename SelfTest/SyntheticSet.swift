import Foundation

// Генератор синтетических подходов для самотеста подсчёта повторений.
//
// Здесь две независимые части:
// 1. Движение запястья: каждая фаза (опускание или подъём) идёт по циклоиде, в паузах покой.
//    Правильный ответ (сколько повторений и когда) известен из построения.
// 2. Модель датчика (SensorModel): как Core Motion превращает настоящее движение
//    в userAcceleration и gravity. Записана отдельно от Shared/, чтобы ошибка знака
//    в счётчике ловилась самотестом, а не повторялась в данных.

/// Стандартное ускорение свободного падения, м/с². Переводит м/с² в g.
let standardGravity = 9.80665

/// Пиковое ускорение циклоиды в g: A(D, T) = 2πD / (T² · g0).
///
/// Циклоидальный закон движения (теория кулачковых механизмов, например
/// Norton, «Cam Design and Manufacturing Handbook»): за время T запястье проходит
/// путь D, x(τ) = D·(τ/T − sin(2πτ/T)/(2π)), a(τ) = 2πD/T² · sin(2πτ/T).
/// Скорость и ускорение в начале и в конце фазы равны нулю, поэтому фазы и паузы
/// стыкуются гладко.
func cycloidPeak(distance: Double, duration: Double) -> Double {
    2 * Double.pi * distance / (duration * duration * standardGravity)
}

extension Exercise {
    /// Номинальный ход запястья, м. Оценка по типичной амплитуде грифа,
    /// не подтверждено, уточнить по записям. Используется только в синтетике.
    var nominalWristTravel: Double {
        switch self {
        case .squat: return 0.50
        case .benchPress: return 0.40
        case .deadlift: return 0.55
        case .overheadPress: return 0.50
        }
    }
}

// MARK: - Векторы и повороты (только для самотеста)

extension Vector3 {
    static let zero = Vector3(0, 0, 0)

    static func + (a: Vector3, b: Vector3) -> Vector3 { Vector3(a.x + b.x, a.y + b.y, a.z + b.z) }
    static func - (a: Vector3, b: Vector3) -> Vector3 { Vector3(a.x - b.x, a.y - b.y, a.z - b.z) }
    static func * (k: Double, a: Vector3) -> Vector3 { Vector3(k * a.x, k * a.y, k * a.z) }
}

/// Матрица 3×3, хранится по строкам.
struct Matrix3: Sendable {
    var row0: Vector3
    var row1: Vector3
    var row2: Vector3

    static let identity = Matrix3(row0: Vector3(1, 0, 0), row1: Vector3(0, 1, 0), row2: Vector3(0, 0, 1))

    /// R · v
    func times(_ v: Vector3) -> Vector3 {
        Vector3(row0.dot(v), row1.dot(v), row2.dot(v))
    }

    /// Rᵀ · v, без построения транспонированной матрицы.
    func transposedTimes(_ v: Vector3) -> Vector3 {
        Vector3(row0.x * v.x + row1.x * v.y + row2.x * v.z,
                row0.y * v.x + row1.y * v.y + row2.y * v.z,
                row0.z * v.x + row1.z * v.y + row2.z * v.z)
    }

    var transposed: Matrix3 {
        Matrix3(row0: Vector3(row0.x, row1.x, row2.x),
                row1: Vector3(row0.y, row1.y, row2.y),
                row2: Vector3(row0.z, row1.z, row2.z))
    }

    static func * (a: Matrix3, b: Matrix3) -> Matrix3 {
        let bt = b.transposed
        return Matrix3(row0: Vector3(a.row0.dot(bt.row0), a.row0.dot(bt.row1), a.row0.dot(bt.row2)),
                       row1: Vector3(a.row1.dot(bt.row0), a.row1.dot(bt.row1), a.row1.dot(bt.row2)),
                       row2: Vector3(a.row2.dot(bt.row0), a.row2.dot(bt.row1), a.row2.dot(bt.row2)))
    }

    /// Поворот из осей часов в мир: R = Rz(ψ) · Ry(θ) · Rx(φ), углы в радианах.
    static func rotation(yaw psi: Double, pitch theta: Double, roll phi: Double) -> Matrix3 {
        let (cz, sz) = (cos(psi), sin(psi))
        let (cy, sy) = (cos(theta), sin(theta))
        let (cx, sx) = (cos(phi), sin(phi))
        let rz = Matrix3(row0: Vector3(cz, -sz, 0), row1: Vector3(sz, cz, 0), row2: Vector3(0, 0, 1))
        let ry = Matrix3(row0: Vector3(cy, 0, sy), row1: Vector3(0, 1, 0), row2: Vector3(-sy, 0, cy))
        let rx = Matrix3(row0: Vector3(1, 0, 0), row1: Vector3(0, cx, -sx), row2: Vector3(0, sx, cx))
        return rz * ry * rx
    }
}

func radians(_ degrees: Double) -> Double {
    degrees * Double.pi / 180
}

// MARK: - Модель датчика

/// Как Core Motion превращает настоящее движение часов в userAcceleration и gravity.
///
/// Гипотеза (та же, что VerticalAcceleration.userAccelerationSign = −1, но записанная
/// независимо, через сырое показание акселерометра): лёжа экраном вверх акселерометр
/// Apple показывает z = −1, в свободном падении 0 (docs/research/coremotion-sign.md).
/// Если проверка на часах покажет обратное, менять оба места.
enum SensorModel {
    /// - Parameters:
    ///   - trueAcceleration: настоящее ускорение запястья в мире, g (ось z мира вверх)
    ///   - rotation: поворот из осей часов в мир
    ///   - gravityEstimate: оценка направления силы тяжести в мире (единичный вектор,
    ///     без ошибки (0, 0, −1))
    ///   - bias: постоянное смещение датчика, g, оси часов
    ///   - noise: шум датчика, g, оси часов
    static func reading(trueAcceleration aW: Vector3, rotation r: Matrix3,
                        gravityEstimate: Vector3 = Vector3(0, 0, -1),
                        bias: Vector3 = .zero, noise: Vector3 = .zero)
        -> (userAcceleration: Vector3, gravity: Vector3)
    {
        // Сырое показание = g_вектор − a (в g, g_вектор = (0, 0, −1)), в осях часов.
        let raw = r.transposedTimes(Vector3(0, 0, -1) - aW)
        let gravity = r.transposedTimes(gravityEstimate)
        let user = raw - gravity + bias + noise
        return (user, gravity)
    }
}

// MARK: - Описание подхода

/// Как меняется ориентация часов во время подхода.
enum OrientationModel: Sendable {
    /// Постоянные углы, градусы: R = Rz(yaw) · Ry(pitch) · Rx(roll).
    case fixed(yaw: Double, pitch: Double, roll: Double)
    /// Каждый угол = случайная база (yaw, roll ∈ [−180°, 180°], pitch ∈ [−90°, 90°])
    /// + amplitude · sin(2πft + фаза), f ∈ [0,05; 0,3] Гц. Вращение само ускорения
    /// запястья не создаёт (упрощение).
    case drifting(amplitudeDegrees: Double)
}

struct SyntheticSetConfig: Sendable {
    var exercise: Exercise
    /// Ход запястья, м.
    var distance: Double
    /// Длительность эксцентрики (опускания) каждого повторения, с.
    var eccentric: [Double]
    /// Длительность концентрики (подъёма) каждого повторения, с.
    var concentric: [Double]
    /// Пауза в дальней от старта точке в каждом повторении, с.
    var pauseAtFar: [Double]
    /// Пауза у старта после каждого повторения, с (после последнего не используется).
    var pauseAtStart: [Double]
    var restBefore = 2.0
    var restAfter = 2.0
    var sampleRateHz = 100.0
    /// Прибавляется ко всем отметкам времени, с.
    var timeOffset = 0.0
    /// Дрожание отметок: U(−j, j), j < 0,5 / fs, чтобы порядок замеров сохранялся.
    var timestampJitter = 0.0
    /// Вероятность выбросить замер.
    var dropProbability = 0.0
    var orientation = OrientationModel.fixed(yaw: 30, pitch: 40, roll: -70)
    /// Ошибка оценки гравитации: угол между оценкой и вертикалью, градусы.
    var gravityErrorDegrees = 0.0
    /// Наибольшая величина горизонтального раскачивания, g.
    var swayAmplitude = 0.0
    /// Длина вектора постоянного смещения датчика, g (направление случайное).
    var biasMagnitude = 0.0
    /// Шум датчика: N(0, σ²) на каждую ось, g.
    var noiseSigma = 0.0
    var seed: UInt64 = 1

    var repCount: Int { eccentric.count }

    /// Подход с одинаковыми фазами и паузами, ход по умолчанию номинальный.
    init(exercise: Exercise, reps: Int, eccentric: Double, concentric: Double,
         pauseAtFar: Double = 0, pauseAtStart: Double = 0, distance: Double? = nil) {
        self.init(exercise: exercise,
                  eccentric: Array(repeating: eccentric, count: reps),
                  concentric: Array(repeating: concentric, count: reps),
                  pauseAtFar: Array(repeating: pauseAtFar, count: reps),
                  pauseAtStart: Array(repeating: pauseAtStart, count: reps),
                  distance: distance)
    }

    init(exercise: Exercise, eccentric: [Double], concentric: [Double],
         pauseAtFar: [Double], pauseAtStart: [Double], distance: Double? = nil) {
        precondition(concentric.count == eccentric.count && pauseAtFar.count == eccentric.count
                     && pauseAtStart.count == eccentric.count, "Массивы фаз разной длины")
        self.exercise = exercise
        self.distance = distance ?? exercise.nominalWristTravel
        self.eccentric = eccentric
        self.concentric = concentric
        self.pauseAtFar = pauseAtFar
        self.pauseAtStart = pauseAtStart
    }
}

/// Моменты одного повторения в «собственном» времени подхода (без timeOffset), с.
struct RepTiming: Sendable {
    /// Середина ухода от старта к дальней точке.
    let departureMid: Double
    /// Приход в дальнюю точку (конец ухода).
    let farArrival: Double
    /// Начало возврата (конец паузы в дальней точке).
    let returnStart: Double
    /// Середина возврата.
    let returnMid: Double
    /// Приход к старту (конец возврата).
    let startArrival: Double
}

/// Один фрагмент движения по циклоиде.
private struct MotionSegment {
    let start: Double
    let duration: Double
    /// Пиковое ускорение со знаком, g: плюс у фазы вверх, минус у фазы вниз.
    let signedPeak: Double
}

/// Сгенерированный подход: замеры датчика и истинное движение.
struct SyntheticSet: Sendable {
    let config: SyntheticSetConfig
    let samples: [MotionSample]
    /// Настоящее ускорение запястья в мире для каждого выданного замера, g.
    let trueAcceleration: [Vector3]
    /// Время каждого выданного замера без timeOffset, с.
    let setTimes: [Double]
    let reps: [RepTiming]
    /// Длительность подхода от начала покоя до конца покоя, с.
    let duration: Double
    /// Оценка гравитации в мире (с ошибкой, если она задана).
    let gravityEstimate: Vector3

    /// Истинное вертикальное ускорение (вверх) для каждого замера, g.
    var trueUp: [Double] { trueAcceleration.map(\.z) }

    /// Окно, в котором должно лежать k-е засчитанное повторение (без timeOffset):
    /// [середина ухода; середина возврата + margin]. Внутри лежит весь горб
    /// дальней точки без фильтра; margin покрывает задержку фильтра.
    func window(_ k: Int, margin: Double) -> ClosedRange<Double> {
        reps[k].departureMid...(reps[k].returnMid + margin)
    }

    init(_ config: SyntheticSetConfig) {
        self.config = config
        var rng = SeededRandom(seed: config.seed)

        // 1. Временная шкала движения.
        let startsAtTop = config.exercise.startPosition == .top
        var segments: [MotionSegment] = []
        var timings: [RepTiming] = []
        var t = config.restBefore
        for k in 0..<config.repCount {
            // Подъём = концентрика, опускание = эксцентрика во всех четырёх упражнениях.
            let departure = startsAtTop ? config.eccentric[k] : config.concentric[k]
            let back = startsAtTop ? config.concentric[k] : config.eccentric[k]
            let departureSign: Double = startsAtTop ? -1 : 1
            let departureStart = t
            segments.append(MotionSegment(start: t, duration: departure,
                                          signedPeak: departureSign * cycloidPeak(distance: config.distance, duration: departure)))
            t += departure
            let farArrival = t
            t += config.pauseAtFar[k]
            let returnStart = t
            segments.append(MotionSegment(start: t, duration: back,
                                          signedPeak: -departureSign * cycloidPeak(distance: config.distance, duration: back)))
            t += back
            timings.append(RepTiming(departureMid: departureStart + departure / 2, farArrival: farArrival,
                                     returnStart: returnStart, returnMid: returnStart + back / 2, startArrival: t))
            if k < config.repCount - 1 {
                t += config.pauseAtStart[k]
            }
        }
        let total = t + config.restAfter
        reps = timings
        duration = total

        // 2. Случайные, но постоянные на весь подход параметры. Порядок вызовов rng
        //    фиксирован, поэтому при одном зерне ориентация и смещение одинаковы.
        let uniform = { (range: ClosedRange<Double>, rng: inout SeededRandom) in
            Double.random(in: range, using: &rng)
        }
        let baseAngles = (uniform(-Double.pi...Double.pi, &rng),
                          uniform(-Double.pi / 2...Double.pi / 2, &rng),
                          uniform(-Double.pi...Double.pi, &rng))
        let driftFrequencies = (uniform(0.05...0.3, &rng), uniform(0.05...0.3, &rng), uniform(0.05...0.3, &rng))
        let driftPhases = (uniform(0...2 * Double.pi, &rng), uniform(0...2 * Double.pi, &rng),
                           uniform(0...2 * Double.pi, &rng))
        let gravityErrorDirection = uniform(0...2 * Double.pi, &rng)
        let swayDirection = uniform(0...2 * Double.pi, &rng)
        let swayFrequencies = (uniform(0.2...0.8, &rng), uniform(0.2...0.8, &rng))
        let swayPhases = (uniform(0...2 * Double.pi, &rng), uniform(0...2 * Double.pi, &rng))
        let biasZ = uniform(-1...1, &rng)
        let biasAzimuth = uniform(0...2 * Double.pi, &rng)

        let beta = radians(config.gravityErrorDegrees)
        // Оценка гравитации отклонена от вертикали на β в постоянном горизонтальном направлении.
        let gHat = Vector3(sin(beta) * cos(gravityErrorDirection), sin(beta) * sin(gravityErrorDirection), -cos(beta))
        gravityEstimate = gHat
        // Раскачивание: |a_h| ≤ swayAmplitude, потому что A_x² + A_y² = swayAmplitude².
        let swayX = config.swayAmplitude * cos(swayDirection)
        let swayY = config.swayAmplitude * sin(swayDirection)
        // Смещение: равномерно случайное направление на сфере, длина biasMagnitude.
        let biasHorizontal = (1 - biasZ * biasZ).squareRoot()
        let bias = config.biasMagnitude * Vector3(biasHorizontal * cos(biasAzimuth),
                                                  biasHorizontal * sin(biasAzimuth), biasZ)

        let fixedRotation: Matrix3?
        let driftAmplitude: Double
        switch config.orientation {
        case let .fixed(yaw, pitch, roll):
            fixedRotation = Matrix3.rotation(yaw: radians(yaw), pitch: radians(pitch), roll: radians(roll))
            driftAmplitude = 0
        case let .drifting(amplitudeDegrees):
            fixedRotation = nil
            driftAmplitude = radians(amplitudeDegrees)
        }

        // 3. Замеры.
        let fs = config.sampleRateHz
        precondition(config.timestampJitter < 0.5 / fs, "Дрожание отметок нарушило бы порядок замеров")
        let sampleCount = Int((total * fs).rounded(.down)) + 1
        var samples: [MotionSample] = []
        var accelerations: [Vector3] = []
        var times: [Double] = []
        samples.reserveCapacity(sampleCount)
        accelerations.reserveCapacity(sampleCount)
        times.reserveCapacity(sampleCount)
        var segmentIndex = 0
        for i in 0..<sampleCount {
            var time = Double(i) / fs
            if config.timestampJitter > 0 {
                time += Double.random(in: -config.timestampJitter...config.timestampJitter, using: &rng)
            }
            if config.dropProbability > 0 && Double.random(in: 0..<1, using: &rng) < config.dropProbability {
                continue
            }
            // Время замера растёт, поэтому номер текущего фрагмента только увеличивается.
            while segmentIndex < segments.count
                && time >= segments[segmentIndex].start + segments[segmentIndex].duration {
                segmentIndex += 1
            }
            var up = 0.0
            if segmentIndex < segments.count && time >= segments[segmentIndex].start {
                let segment = segments[segmentIndex]
                up = segment.signedPeak * sin(2 * Double.pi * (time - segment.start) / segment.duration)
            }
            let aW = Vector3(swayX * sin(2 * Double.pi * swayFrequencies.0 * time + swayPhases.0),
                             swayY * sin(2 * Double.pi * swayFrequencies.1 * time + swayPhases.1),
                             up)
            let rotation = fixedRotation ?? Matrix3.rotation(
                yaw: baseAngles.0 + driftAmplitude * sin(2 * Double.pi * driftFrequencies.0 * time + driftPhases.0),
                pitch: baseAngles.1 + driftAmplitude * sin(2 * Double.pi * driftFrequencies.1 * time + driftPhases.1),
                roll: baseAngles.2 + driftAmplitude * sin(2 * Double.pi * driftFrequencies.2 * time + driftPhases.2))
            var noise = Vector3.zero
            if config.noiseSigma > 0 {
                noise = Vector3(rng.gaussian(sigma: config.noiseSigma), rng.gaussian(sigma: config.noiseSigma),
                                rng.gaussian(sigma: config.noiseSigma))
            }
            let reading = SensorModel.reading(trueAcceleration: aW, rotation: rotation,
                                              gravityEstimate: gHat, bias: bias, noise: noise)
            samples.append(MotionSample(time: config.timeOffset + time,
                                        userAcceleration: reading.userAcceleration, gravity: reading.gravity))
            accelerations.append(aW)
            times.append(time)
        }
        self.samples = samples
        trueAcceleration = accelerations
        setTimes = times
    }
}
