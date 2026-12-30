import SwiftUI
import KnulliCore

struct TransferPanel: View {
    let jobs: [TransferJob]

    private var active: TransferJob? {
        jobs.first(where: { $0.status == .running })
    }

    private var queuedCount: Int {
        jobs.filter { $0.status == .queued }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let active {
                HStack(alignment: .firstTextBaseline) {
                    Text(active.kind == .push ? "Copying to device" : "Copying to Mac")
                        .font(.headline)
                        .foregroundStyle(Palette.text)
                    Spacer()
                    Text("\(active.percent)%")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(Palette.text)
                }
                ProgressView(value: active.fraction)
                    .progressViewStyle(.linear)
                    .tint(Palette.accent)
                    .frame(height: 8)
                HStack {
                    Text(detail(for: active))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                    Spacer()
                    if let eta = eta(for: active) {
                        Text(eta)
                            .foregroundStyle(Palette.muted)
                    }
                }
                .font(.caption)
            }
            ForEach(Array(jobs.suffix(3).reversed())) { job in
                if job.status != .running {
                    HStack(spacing: 8) {
                        Image(systemName: icon(for: job))
                        Text(job.displayName)
                            .lineLimit(1)
                        Spacer()
                        statusLabel(job)
                    }
                    .font(.caption)
                    .foregroundStyle(Palette.text)
                }
            }
            if queuedCount > 0, active != nil {
                Text("\(queuedCount) waiting")
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
            }
        }
        .padding(12)
        .background(Palette.panelRaised)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
        .animation(.easeInOut(duration: Motion.fade), value: active?.bytesTransferred)
    }

    private func detail(for job: TransferJob) -> String {
        var parts: [String] = [job.displayName]
        if let total = job.totalBytes, total > 0 {
            parts.append("\(ByteFormat.string(from: job.bytesTransferred)) of \(ByteFormat.string(from: total))")
        } else if job.bytesTransferred > 0 {
            parts.append(ByteFormat.string(from: job.bytesTransferred))
        }
        if let bps = job.bytesPerSecond, bps > 1 {
            parts.append("\(ByteFormat.string(from: Int64(bps)))/s")
        }
        if let total = job.filesTotal, total > 1 {
            parts.append("file \(min(job.filesCompleted + 1, total)) of \(total)")
        }
        return parts.joined(separator: " · ")
    }

    private func eta(for job: TransferJob) -> String? {
        guard let total = job.totalBytes, total > job.bytesTransferred,
              let bps = job.bytesPerSecond
        else { return nil }
        guard let seconds = TransferMath.etaSeconds(remaining: total - job.bytesTransferred, bytesPerSecond: bps) else {
            return nil
        }
        let label = DurationFormat.eta(seconds)
        return label.isEmpty ? nil : label
    }

    private func icon(for job: TransferJob) -> String {
        switch job.status {
        case .queued: return "clock"
        case .running: return "arrow.right.doc.on.clipboard"
        case .succeeded: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        }
    }

    @ViewBuilder
    private func statusLabel(_ job: TransferJob) -> some View {
        switch job.status {
        case .queued:
            Text("Queued").foregroundStyle(Palette.muted)
        case .running:
            EmptyView()
        case .succeeded:
            Text("Done").foregroundStyle(Palette.success)
        case let .failed(message):
            Text(message).foregroundStyle(Palette.danger).lineLimit(1)
        }
    }
}
