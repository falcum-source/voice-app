// The call on the lock screen and in the Dynamic Island while you're in voice (the app starts and updates it:
// Runner/CallActivityManager.swift, from lib/call_activity.dart).
import ActivityKit
import SwiftUI
import WidgetKit

@main
struct CallActivityBundle: WidgetBundle {
  var body: some Widget {
    CallActivityWidget()
  }
}

private let accent = Color(red: 0.36, green: 0.55, blue: 1.0)
private let live = Color(red: 0.25, green: 0.84, blue: 0.47)
private let danger = Color(red: 0.96, green: 0.30, blue: 0.33)
private let card = Color(red: 0.10, green: 0.17, blue: 0.40)

private extension CallActivityAttributes.ContentState {
  var title: String { dm ? "Call with \(room)" : room }

  var micIcon: String {
    if deafened { return "speaker.slash.fill" }
    return micOn ? "mic.fill" : "mic.slash.fill"
  }

  var micColor: Color { micOn && !deafened ? live : danger }

  var statusText: String? {
    switch status {
    case "connecting": return "Connecting…"
    case "reconnecting": return "Reconnecting…"
    default: return nil
    }
  }

  /// "ben, sam and 2 others", or nil when you're alone.
  var others: String? {
    let rest = count - 1
    if rest <= 0 { return "Just you" }
    if names.isEmpty { return rest == 1 ? "1 other" : "\(rest) others" }
    let shown = names.prefix(3)
    let more = rest - shown.count
    return shown.joined(separator: ", ") + (more > 0 ? " +\(more)" : "")
  }
}

struct CallActivityWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: CallActivityAttributes.self) { context in
      LockScreenCall(state: context.state)
        .activityBackgroundTint(card.opacity(0.88))
        .activitySystemActionForegroundColor(.white)
    } dynamicIsland: { context in
      let state = context.state
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          CallIcon(state: state, size: 40)
            .padding(.leading, 4)
        }
        DynamicIslandExpandedRegion(.trailing) {
          PeopleCount(count: state.count)
            .padding(.trailing, 4)
        }
        DynamicIslandExpandedRegion(.center) {
          VStack(alignment: .leading, spacing: 2) {
            Text(state.title)
              .font(.headline)
              .lineLimit(1)
            Subtitle(state: state)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        DynamicIslandExpandedRegion(.bottom) {
          VStack(spacing: 8) {
            if let others = state.others {
              Text(others)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            CallButtons(state: state)
          }
          .padding(.horizontal, 4)
        }
      } compactLeading: {
        Image(systemName: state.micIcon)
          .foregroundStyle(state.micColor)
      } compactTrailing: {
        Text(state.since, style: .timer)
          .monospacedDigit()
          .font(.caption.weight(.semibold))
          .foregroundStyle(live)
          .multilineTextAlignment(.trailing)
          .frame(maxWidth: 46)
      } minimal: {
        Image(systemName: state.micIcon)
          .foregroundStyle(state.micColor)
      }
      .keylineTint(accent)
    }
  }
}

private struct LockScreenCall: View {
  let state: CallActivityAttributes.ContentState

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .center, spacing: 12) {
        CallIcon(state: state, size: 44)
        VStack(alignment: .leading, spacing: 2) {
          Text(state.title)
            .font(.headline)
            .foregroundStyle(.white)
            .lineLimit(1)
          Subtitle(state: state)
        }
        Spacer(minLength: 8)
        PeopleCount(count: state.count)
      }
      if let others = state.others {
        Text(others)
          .font(.subheadline)
          .foregroundStyle(.white.opacity(0.75))
          .lineLimit(1)
      }
      CallButtons(state: state)
    }
    .padding(16)
  }
}

/// The mic (or deafened) state in a round badge.
private struct CallIcon: View {
  let state: CallActivityAttributes.ContentState
  let size: CGFloat

  var body: some View {
    ZStack {
      Circle().fill(state.micColor.opacity(0.22))
      Image(systemName: state.micIcon)
        .font(.system(size: size * 0.42, weight: .semibold))
        .foregroundStyle(state.micColor)
    }
    .frame(width: size, height: size)
  }
}

/// "Server · 12:34", or what's happening while it connects.
private struct Subtitle: View {
  let state: CallActivityAttributes.ContentState

  var body: some View {
    HStack(spacing: 4) {
      if let status = state.statusText {
        Text(status)
      } else {
        if !state.server.isEmpty {
          Text(state.server).lineLimit(1)
          Text("·")
        }
        Text(state.since, style: .timer)
          .monospacedDigit()
      }
    }
    .font(.subheadline)
    .foregroundStyle(.white.opacity(0.7))
  }
}

private struct PeopleCount: View {
  let count: Int

  var body: some View {
    HStack(spacing: 4) {
      Text("\(count)")
        .font(.system(size: 28, weight: .bold, design: .rounded))
        .monospacedDigit()
      Image(systemName: count == 1 ? "person.fill" : "person.2.fill")
        .font(.system(size: 14, weight: .semibold))
    }
    .foregroundStyle(.white)
  }
}

/// Mute, Deafen and Leave (iOS 17 runs them without opening the app; older iOS shows none).
private struct CallButtons: View {
  let state: CallActivityAttributes.ContentState

  var body: some View {
    if #available(iOS 17.0, *) {
      HStack(spacing: 8) {
        Button(intent: CallToggleMicIntent()) {
          Label(state.micOn && !state.deafened ? "Mute" : "Unmute", systemImage: state.micOn && !state.deafened ? "mic.slash.fill" : "mic.fill")
            .frame(maxWidth: .infinity)
        }
        .tint(.white.opacity(0.18))
        .disabled(state.serverMuted && !state.deafened)
        Button(intent: CallToggleDeafenIntent()) {
          Label(state.deafened ? "Undeafen" : "Deafen", systemImage: state.deafened ? "speaker.wave.2.fill" : "speaker.slash.fill")
            .frame(maxWidth: .infinity)
        }
        .tint(.white.opacity(0.18))
        Button(intent: CallLeaveIntent()) {
          Label("Leave", systemImage: "phone.down.fill")
            .frame(maxWidth: .infinity)
        }
        .tint(danger)
      }
      .buttonStyle(.borderedProminent)
      .buttonBorderShape(.capsule)
      .font(.caption.weight(.semibold))
      .labelStyle(.titleAndIcon)
      .foregroundStyle(.white)
    }
  }
}
