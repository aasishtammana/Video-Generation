import SwiftUI
import UIKit

/// First screen: pick the trip's dates.
struct SetupView: View {
    @EnvironmentObject var model: AppModel
    @State private var preset: DatePreset = .week
    @State private var appeared = false

    enum DatePreset: String, CaseIterable, Identifiable {
        case week = "Last 7 days"
        case twoWeeks = "Last 14 days"
        case month = "Last 30 days"
        case custom = "Custom"

        var id: String { rawValue }

        var days: Int? {
            switch self {
            case .week: return 7
            case .twoWeeks: return 14
            case .month: return 30
            case .custom: return nil
            }
        }
    }

    var body: some View {
        ZStack {
            AuroraBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    header
                    steps
                    datesCard
                    if let error = model.errorMessage {
                        errorCard(error)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 24)
                .padding(.bottom, 40)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 24)
            }
            .scrollIndicators(.hidden)
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                Theme.haptic(.medium)
                model.findShots()
            } label: {
                Label("Find my best shots", systemImage: "sparkles")
            }
            .buttonStyle(GlowButtonStyle())
            .padding(.horizontal, 22)
            .padding(.bottom, 8)
        }
        .onAppear {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.8)) { appeared = true }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "film.stack.fill")
                    .foregroundStyle(Theme.sunset)
                Text("TRIPREEL")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .tracking(3)
            }
            (Text("Your trip,\ncut like a\n") + Text("creator.").foregroundStyle(Theme.sunset))
                .font(Theme.display(46))
                .lineSpacing(-4)
            Text("Pick the dates. TripReel finds your best shots and edits them into a 9:16 reel with beat cuts, motion and titles.")
                .font(.system(size: 16, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var steps: some View {
        HStack(spacing: 10) {
            StepBadge(icon: "wand.and.stars", text: "Picks the\nbest shots")
            StepBadge(icon: "metronome.fill", text: "Cuts to\nthe beat")
            StepBadge(icon: "paperplane.fill", text: "Ready for\nInstagram")
        }
    }

    private var datesCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionLabel(text: "When was the trip?")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(DatePreset.allCases) { option in
                        Chip(title: option.rawValue, selected: preset == option) {
                            preset = option
                            apply(option)
                        }
                    }
                }
            }
            VStack(spacing: 0) {
                DatePicker("From", selection: $model.settings.startDate, displayedComponents: .date)
                Divider().overlay(Theme.cardBorder).padding(.vertical, 8)
                DatePicker("To", selection: $model.settings.endDate,
                           in: model.settings.startDate..., displayedComponents: .date)
            }
            .font(.system(size: 16, weight: .semibold, design: .rounded))
            .tint(Theme.accent)
            .onChange(of: model.settings.startDate) { _, _ in syncPreset() }
            .onChange(of: model.settings.endDate) { _, _ in syncPreset() }

            Text(rangeSummary)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.secondaryText)
        }
        .card()
    }

    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.orange)
            if message.contains("Settings") {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(GlassButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var rangeSummary: String {
        let calendar = Calendar.current
        let days = (calendar.dateComponents([.day], from: calendar.startOfDay(for: model.settings.startDate),
                                            to: calendar.startOfDay(for: model.settings.endDate)).day ?? 0) + 1
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return "\(formatter.string(from: model.settings.startDate)) – \(formatter.string(from: model.settings.endDate))  ·  \(max(days, 1)) day\(days == 1 ? "" : "s")"
    }

    private func apply(_ option: DatePreset) {
        guard let days = option.days else { return }
        let now = Date()
        model.settings.endDate = now
        model.settings.startDate = Calendar.current.date(byAdding: .day, value: -(days - 1), to: now) ?? now
    }

    private func syncPreset() {
        let calendar = Calendar.current
        let span = (calendar.dateComponents([.day], from: calendar.startOfDay(for: model.settings.startDate),
                                            to: calendar.startOfDay(for: model.settings.endDate)).day ?? 0) + 1
        let endsToday = calendar.isDateInToday(model.settings.endDate)
        let match = DatePreset.allCases.first { $0.days == span && endsToday }
        preset = match ?? .custom
    }
}

private struct StepBadge: View {
    let icon: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.sunsetDiagonal)
            Text(text)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.cardBorder))
    }
}
