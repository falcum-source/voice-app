#ifndef RUNNER_PERF_GRAPH_H_
#define RUNNER_PERF_GRAPH_H_

// The performance graph's own window (Settings → Performance, see lib/ui/perf_graph_window.dart): the app's processor
// and graphics card use over the last 5 minutes, drawn with GDI+ in a plain window of its own, so it can sit next to
// a game while testing. It's a separate window: it never touches the main window or its see-through glass.

#include <windows.h>

#include <functional>
#include <string>
#include <vector>

namespace perf_graph {

// Opens the window (or brings it forward). [on_closed] runs when the person closes it.
void Open(std::function<void()> on_closed);

// Closes it, if open (without calling on_closed).
void Close();

// What it shows: [readings] oldest first, 5 numbers each (app processor, whole computer, graphics card 3D,
// encoding, decoding; percent, below 0 when unknown), and two lines of text above the charts.
void Update(const std::vector<double>& readings, bool has_gpu, const std::wstring& status, const std::wstring& detail);

}  // namespace perf_graph

#endif  // RUNNER_PERF_GRAPH_H_
