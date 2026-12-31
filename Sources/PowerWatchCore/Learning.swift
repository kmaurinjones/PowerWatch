import Foundation

package enum ProcessChoice: String, Codable {
    case inspected, cancelled, keep, quit
}

package struct Episode: Codable, Equatable {
    package let key: Int64, begin: Int, family: String, entry: Int
    package var duration: Int, end: Int, resumed = false
    package var choice: ProcessChoice?
    package var features = [Double](), close: Bool?, labelMinute = 0

    package init(key: Int64, begin: Int, family: String, duration: Int) {
        self.key = key
        self.begin = begin
        self.family = family
        self.entry = duration
        self.duration = duration
        end = begin
    }
}

package struct PreferenceFit {
    package let size: Int, correct: Int, baseline: Int, falsePositives: Int, keeps: Int
    package static let inputs = ["Intercept","Quiet time","Footprint","Terminal attached","Child count","Recent chat activity","Last speaker","Turn finished"]
    package let weights: [Double]
    package var passes: Bool {
        size >= 20 && keeps >= 5 && size-keeps >= 5 && falsePositives*10 <= keeps && correct > baseline
    }

    package static func score(_ weights: [Double], _ values: [Double]) -> Double {
        1 / (1 + exp(-zip(weights, values).reduce(0.0) { $0 + $1.0 * $1.1 }))
    }

    init?(_ labels: [Episode], hints: [Episode]) {
        guard labels.count >= 50 else { return nil }
        // Reserve newer decisions and keep every launch in only one partition.
        let cutoff = labels[labels.count * 3 / 4].labelMinute
        let test = labels.filter { $0.labelMinute >= cutoff }
        let held = Set(test.map(\.key))
        let train = labels.filter { $0.labelMinute < cutoff && !held.contains($0.key) }
        let positives = train.filter { $0.close == true }.count
        guard positives >= 8 && train.count - positives >= 8 else { return nil }
        let prior = hints.filter { $0.labelMinute < cutoff && !held.contains($0.key) }
        let weak = prior.filter { $0.choice == .inspected }.count
        let weakWeight = min(0.1, Double(train.count) * 0.1 / Double(max(1,weak)))
        let examples = train.map { ($0,1.0) } + prior.map { ($0, $0.choice == .cancelled ? 0.8 : weakWeight) }
        let total = examples.reduce(0.0) { $0 + $1.1 }
        var w = Array(repeating: 0.0, count: Self.inputs.count)
        for _ in 0..<120 {
            var gradient = w.map { -0.02 * $0 }
            gradient[0] = 0
            for (row,weight) in examples {
                let delta = ((row.close == true ? 1.0 : 0.0) - Self.score(w,row.features)) * weight / total
                for i in row.features.indices { gradient[i] += delta * row.features[i] }
            }
            for i in w.indices { w[i] += 0.45 * gradient[i] }
        }
        weights = w
        size = test.count
        keeps = test.filter { $0.close == false }.count
        var hits = 0, errors = 0, rule = 0
        for row in test {
            let predicted = Self.score(w,row.features) >= 0.8
            if predicted == row.close { hits += 1 } else if predicted { errors += 1 }
            if (row.features[1] >= 1) == row.close { rule += 1 }
        }
        correct = hits
        falsePositives = errors
        baseline = max(rule,keeps)
    }
}

package struct Learning {
    package let count: Int, labels: Int, keeps: Int, cancellations: Int, inspections: Int
    package let fit: PreferenceFit?
    package var families = [String:PreferenceFit]()
    package var ready: Bool { count >= 500 && labels >= 100 && fit?.passes == true }
    package var progress: Double { (min(1,Double(count)/500) + min(1,Double(labels)/100))/2 }
    package var level: Int {
        if ready { return families.isEmpty ? 4 : 5 }
        if count >= 200 && labels >= 50 { return 3 }
        return count >= 50 ? 2 : 1
    }
    package var title: String {
        ["Observing","Recognizing patterns","Learning your habits","Personalized","Fine-tuned"][level-1]
    }
    package init(_ episodes: [Episode], choices: [Int64:Episode] = [:]) {
        count = episodes.count
        let hints = choices.values.filter { $0.choice == .inspected || $0.choice == .cancelled }
        cancellations = hints.filter { $0.choice == .cancelled }.count
        inspections = hints.count - cancellations
        let explicit = choices.values.filter { $0.choice == .keep || $0.choice == .quit }
        let decisions = (episodes + explicit).filter { $0.close != nil && [5,PreferenceFit.inputs.count].contains($0.features.count) }.sorted { $0.labelMinute < $1.labelMinute }
        labels = decisions.count
        keeps = decisions.filter { $0.close == false }.count
        fit = count >= 200 ? PreferenceFit(decisions,hints:hints) : nil
        if ready && count >= 2000 && labels >= 300 {
            for (family,rows) in Dictionary(grouping: decisions, by: \.family) where rows.count >= 100 {
                if let model = PreferenceFit(rows,hints:hints.filter { $0.family == family }), model.passes { families[family] = model }
            }
        }
    }

    package func advice(_ group: Session) -> String? {
        guard ready, group.episode != nil, let model = families[group.family] ?? fit else { return nil }
        let score = PreferenceFit.score(model.weights,group.features)
        let source = families[group.family] == nil ? "Personalized" : "Personalized for \(group.family)"
        if score >= 0.8 && group.candidate { return "\(source) · Similar to sessions you’d close. Investigate first." }
        if score <= 0.2 { return "\(source) · Similar to sessions you’d keep." }
        return "\(source) · No clear preference. Use the activity evidence."
    }

    // Conditional Kaplan–Meier estimate. A lost observation is right-censored.
    package static func returnRate(_ episodes: [Episode], group: Session) -> (rate: Double, count: Int, family: Bool)? {
        let t = group.quiet, end = t + 120
        let eligible = episodes.filter { $0.key != group.id && $0.entry <= t && $0.duration > t }
        let family = eligible.filter { $0.family == group.family }
        let pool = family.count >= 50 ? family : eligible
        guard pool.count >= 50 else { return nil }
        var risk = pool.count, survival = 1.0, observed = 0
        let times = Dictionary(grouping: pool, by: \.duration)
        for time in times.keys.sorted() where time <= end {
            let rows = times[time]!
            let events = rows.filter(\.resumed).count
            survival *= 1 - Double(events) / Double(risk)
            observed += time == end ? rows.count : events
            risk -= rows.count
        }
        guard risk + observed >= 30, risk > 0 || times[end] != nil || survival == 0 else { return nil }
        return (1-survival,pool.count,family.count >= 50)
    }
}
