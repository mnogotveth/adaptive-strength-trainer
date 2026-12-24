import Foundation

// Таймер отдыха.
// Опорный пульс 80, пик 140, порог 80 + 0,5 · 60 = 110, окно 60-120 с, конец подхода в t = 0.

func runRestTimerTests(_ t: TestRunner) {
    t.section("Отдых: пульс 80 → 140, порог 110, окно 60-120 с")

    /// Подход от −30 до 0 с, пульс 80 до него и `peak` в нём, затем замеры отдыха.
    func timer(baseline: Double? = 80, peak: Double? = 140, window: WatchFlow.RestWindow? = .normal,
               _ samples: [(bpm: Double, t: Double)] = []) -> WatchFlow.RestTimer {
        var timer = WatchFlow.RestTimer()
        if let baseline { timer.addHeartRate(bpm: baseline, t: -40) }
        timer.setStarted(t: -30)
        if let peak { timer.addHeartRate(bpm: peak, t: -5) }
        timer.setEnded(t: 0, window: window)
        for sample in samples { timer.addHeartRate(bpm: sample.bpm, t: sample.t) }
        return timer
    }
    /// Первый момент, когда tick дал true, при проверке раз в секунду, и чем кончился отдых.
    func end(_ timer: WatchFlow.RestTimer, until limit: Int = 400) -> (t: Int, reason: WatchFlow.RestState.End?)? {
        var timer = timer
        for second in 0...limit where timer.tick(t: Double(second)) { return (second, timer.state?.end) }
        return nil
    }
    func text(_ end: (t: Int, reason: WatchFlow.RestState.End?)?) -> String {
        end.map { "\($0.t) с, \($0.reason?.rawValue ?? "nil")" } ?? "не закончился"
    }

    var recovered = timer([(108, 50), (106, 55)])
    t.checkClose(recovered.state?.recoveryBpm ?? .nan, 110, tolerance: 1e-9, "порог восстановления")
    t.check(recovered.state?.end == nil && recovered.state?.startedAt == 0, "до первого tick отдых идёт, начало в 0")
    let early = recovered.tick(t: 59.9)
    let onTime = recovered.tick(t: 60)
    let again = [60, 61, 120, 500].map { recovered.tick(t: $0) }
    t.check(!early && onTime && recovered.state?.end == .pulse,
            "замеры 108 и 106: в 59,9 с \(early), в 60 с \(onTime), причина \(recovered.state?.end?.rawValue ?? "nil")")
    t.check(again.allSatisfy { !$0 }, "после окончания только false: \(again)")

    var stale = timer([(108, 35), (106, 40)])
    let atMin = stale.tick(t: 60)
    stale.addHeartRate(bpm: 107, t: 62)
    let fresh = stale.tick(t: 62)
    t.check(!atMin && fresh && stale.state?.end == .pulse,
            "последний замер в 40 с: в 60 с \(atMin) (замеру 20 с, старше 15), после замера в 62 с \(fresh)")
    var edge = timer([(108, 40), (106, 45)])
    let edgeEnds = edge.tick(t: 60)
    t.check(edgeEnds, "замеру ровно 15 с: ещё годится, \(edgeEnds)")

    let bouncing = end(timer([(108, 50), (130, 55), (108, 58)]))
    t.check(bouncing?.t == 120 && bouncing?.reason == .time, "108, 130, 108: \(text(bouncing)); ожидалось 120 с по времени")

    let noPulse = end(timer(baseline: nil, peak: nil))
    t.check(noPulse?.t == 120 && noPulse?.reason == .time, "без пульса: \(text(noPulse))")
    let low: [(bpm: Double, t: Double)] = [(81, 50), (81, 55)]
    let noBaseline = end(timer(baseline: nil, low))
    t.check(noBaseline?.t == 120 && noBaseline?.reason == .time, "до подхода пульса не было: \(text(noBaseline))")
    let smallRise = end(timer(peak: 99, low))
    t.check(smallRise?.t == 120 && timer(peak: 99).state?.recoveryBpm == nil, "пик 99 при опорном 80 (подъём 19): \(text(smallRise)), порога нет")
    let enoughRise = end(timer(peak: 100, low))
    t.check(enoughRise?.t == 60 && enoughRise?.reason == .pulse, "пик 100 (подъём ровно 20): \(text(enoughRise))")

    let exact = end(timer([(110, 50), (110, 55)]))
    t.check(exact?.t == 60, "пульс ровно 110: \(text(exact))")
    let above = end(timer([(110.1, 50), (110.1, 55)]))
    t.check(above?.t == 120, "пульс 110,1: \(text(above))")

    // Пульс запаздывает: 160 пришло через 10 с после подхода, порог поднялся до 120.
    let latePeak = timer([(160, 10), (119, 50), (119, 55)])
    t.checkClose(latePeak.state?.recoveryBpm ?? .nan, 120, tolerance: 1e-9, "пик 160 после конца подхода учтён, порог")
    t.check(end(latePeak)?.t == 60, "при новом пороге 119 достаточно: \(text(end(latePeak)))")

    // Замер, снятый до подхода, но пришедший после нажатия «Начать подход».
    var delayed = WatchFlow.RestTimer()
    delayed.addHeartRate(bpm: 95, t: -60)
    delayed.setStarted(t: -30)
    delayed.addHeartRate(bpm: 80, t: -31)
    delayed.addHeartRate(bpm: 140, t: -5)
    delayed.setEnded(t: 0, window: .normal)
    t.checkClose(delayed.state?.recoveryBpm ?? .nan, 110, tolerance: 1e-9, "запоздавший замер 80 отнесён к опорному, порог")

    t.section("Отдых: окна, отмена, негодный ввод")
    var heavy = timer(window: .heavy, [(106, 170), (106, 175)])
    let before = heavy.tick(t: 179.9)
    let after = heavy.tick(t: 180)
    t.check(!before && after, "тяжёлый подход, пульс упал давно: в 179,9 с \(before), в 180 с \(after)")
    let heavyByTime = end(timer(window: .heavy))
    t.check(heavyByTime?.t == 300, "тяжёлый подход, пульс не упал: \(text(heavyByTime))")

    var junk = timer([(108, 50)])
    let clean = junk.state
    for (bpm, time) in [(Double.nan, 51.0), (0, 52), (-5, 53), (.infinity, 54), (100, .nan)] { junk.addHeartRate(bpm: bpm, t: time) }
    junk.setStarted(t: .nan)
    let junkTick = junk.tick(t: .nan)
    t.check(junk.state == clean && !junkTick, "NaN, 0, −5, ∞ и время NaN не меняют ничего")
    junk.addHeartRate(bpm: 106, t: 55)
    let junkEnd = end(junk)
    t.check(junkEnd?.t == 60 && junkEnd?.reason == .pulse, "и не считаются «последними замерами»: \(text(junkEnd))")

    var slept = timer()
    let wake = slept.tick(t: 5000)
    let wakeAgain = slept.tick(t: 5001)
    t.check(wake && !wakeAgain && slept.state?.end == .time, "первый tick через 5000 с: \(wake), следующий \(wakeAgain)")

    var idle = WatchFlow.RestTimer()
    let idleTick = idle.tick(t: 1000)
    t.check(!idleTick && idle.state == nil, "без отдыха tick даёт false")
    t.check(timer(window: nil).state == nil, "окна нет (последний подход плана): отдыха нет")
    var cancelled = timer()
    cancelled.cancel()
    let cancelledTick = cancelled.tick(t: 500)
    t.check(cancelled.state == nil && !cancelledTick, "cancel убирает отдых")
    var next = timer()
    next.setStarted(t: 20)
    let nextTick = next.tick(t: 500)
    t.check(next.state == nil && !nextTick, "новый подход убирает отдых")
}
