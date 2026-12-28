import SwiftUI

/// 動作の重さ・強制終了の原因を調べるための記録（端末内にだけ保存）
struct HealthLog: Codable {
    /// ゲーム画面（Webプロセス）が強制終了された回数
    var terminations = 0
    /// 強制終了までにかかった時間（秒）。新しい順に最大10件
    var terminationUptimes: [Double] = []
    /// 強制終了の直前にメモリ警告が来ていた回数
    var terminationsAfterWarning = 0
    var lastTermination: Date?
    /// iOS からのメモリ不足の警告を受けた回数
    var memoryWarnings = 0
    /// 母港で先回りして再読み込みした回数
    var autoRefreshes = 0

    private static let key = "healthLog"

    static func load() -> HealthLog {
        guard let data = UserDefaults.standard.data(forKey: key),
              let log = try? JSONDecoder().decode(HealthLog.self, from: data) else { return HealthLog() }
        return log
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    mutating func recordTermination(uptime: TimeInterval, memoryWarned: Bool) {
        terminations += 1
        if memoryWarned { terminationsAfterWarning += 1 }
        lastTermination = Date()
        // 読み込み直後の失敗は「長時間で増えるメモリ」とは別の原因なので目安に入れない
        if uptime > 120 { terminationUptimes = Array(([uptime] + terminationUptimes).prefix(10)) }
    }

    /// 自動再読み込みの目安：直近5回の強制終了のうち一番短かった時間の8割（最短10分）
    var refreshThreshold: TimeInterval? {
        guard let shortest = terminationUptimes.prefix(5).min() else { return nil }
        return max(600, shortest * 0.8)
    }
}

/// アプリ本体（艦ブラ）が今使っているメモリ（MB）。ゲーム画面の分は iOS の仕組み上ここに含まれない
func appMemoryMB() -> Double? {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : nil
}

struct DiagnosticsSheet: View {
    @ObservedObject var web: WebController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Form {
                    let log = web.health
                    Section {
                        row("今のページを開いてから", minutes(context.date.timeIntervalSince(web.sessionStart)))
                        row("ゲーム画面の強制終了", "\(log.terminations) 回")
                        if !log.terminationUptimes.isEmpty {
                            row("強制終了までの時間（新しい順）",
                                log.terminationUptimes.prefix(5).map { minutes($0) }.joined(separator: "、"))
                        }
                        if let last = log.lastTermination {
                            row("最後の強制終了", last.formatted(date: .abbreviated, time: .shortened))
                        }
                        row("iOSからのメモリ警告", "\(log.memoryWarnings) 回")
                        row("母港での先回り再読み込み", "\(log.autoRefreshes) 回")
                        if let mb = appMemoryMB() { row("アプリ本体のメモリ", String(format: "%.0f MB", mb)) }
                    } header: {
                        Text("記録")
                    } footer: {
                        Text("「強制終了」は、ゲーム画面の処理がメモリ不足で iOS に止められた回数です。毎回だいたい同じ時間で起きていれば、プレイ中にメモリが少しずつ増えているのが原因です。")
                    }

                    Section {
                        Toggle("母港で先回りして再読み込み", isOn: $web.autoRefresh)
                        if let t = web.refreshThreshold {
                            row("再読み込みの目安", "ページを開いてから約\(Int(t / 60))分以降")
                        } else {
                            row("再読み込みの目安", "メモリ警告を受けたとき（強制終了の記録がたまると時間でも判断）")
                        }
                    } footer: {
                        Text("戦闘中などに突然落ちる代わりに、母港に戻ったタイミングで読み込み直します。")
                    }

                    Section {
                        Button("記録をリセット", role: .destructive) { web.resetHealth() }
                    }
                }
            }
            .navigationTitle("診断")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("閉じる") { dismiss() } } }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }

    private func minutes(_ t: TimeInterval) -> String { "\(Int(t / 60))分" }
}
