// SPDX-License-Identifier: GPL-3.0-or-later
#include "../../kernel/reclaim.h"
#include <cassert>
#include <initializer_list>

int main() {
  using idroid::reclaim::urgent;
  constexpr long ram = 7568404, swap = 7568400;
  // Observed at the suspension of NewTerm, App Store and YouTube.
  for (long kb : {3254056L, 3279208L, 2968364L}) {
    assert(!urgent(ram, kb, 35000, swap, 5458960, true, false));
  }
  assert(!urgent(ram, 3200000, 35000, swap, 10000, true, false));
  assert(!urgent(ram, 1100000, 35000, swap, 10000, false, false));
  assert(!urgent(ram, 1100000, 35000, swap, 10000, true, true));
  assert(!urgent(ram, 1100000, -1, swap, 10000, true, false));
  assert(urgent(ram, 1100000, 35000, 0, 0, true, false));
  assert(urgent(ram, 2000000, 35000, swap, swap/20, true, false));
  assert(!urgent(ram, 2000000, 35000, swap, swap/20+1, true, false));

  using idroid::reclaim::guest_oom_score_adj;
  using idroid::reclaim::should_raise_oom_adj;
  // Children forked from a protected launchd (-350) must still be raised.
  assert(should_raise_oom_adj(-350, 700));
  assert(should_raise_oom_adj(-350, 550));
  assert(should_raise_oom_adj(-350, 350));
  assert(should_raise_oom_adj(-350, 150));
  assert(should_raise_oom_adj(0, 550));
  assert(!should_raise_oom_adj(700, 550));
  assert(!should_raise_oom_adj(350, 350));

  assert(guest_oom_score_adj(true, false, false) == 700);
  assert(guest_oom_score_adj(false, true, true) == 550);
  assert(guest_oom_score_adj(false, false, false) == 350);
  assert(guest_oom_score_adj(false, true, false) == 150);
}
