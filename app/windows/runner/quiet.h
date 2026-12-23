#ifndef RUNNER_QUIET_H_
#define RUNNER_QUIET_H_

// Whether nobody is at the computer, for fetching an update in the meantime (lib/quiet_update.dart). Only reads.
namespace quiet {

struct Moment {
  int idle_seconds = 0;      // since the mouse or keyboard was last used, in any program (a controller doesn't count)
  bool full_screen = false;  // a game, video or presentation covers the screen
  int metered = -1;          // 1: the connection is paid by what it carries, 0: it isn't or can't be read,
                             // -1: not known yet, asked meanwhile (ask again in a second)
};
Moment Read();

}  // namespace quiet

#endif  // RUNNER_QUIET_H_
