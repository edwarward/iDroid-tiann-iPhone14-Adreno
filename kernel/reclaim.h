// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

namespace idroid::reclaim {

// Linux intentionally uses idle pages for file cache. On a 7.2 GiB device
// MemFree was 35 MiB with >3 GiB available. Treating that alone as an
// emergency killed suspended apps and the services that supply the UI.
constexpr bool urgent(long total, long available, long free, long swap_total,
                      long swap_free, bool booted, bool mac) {
  if (mac || total <= 0 || available < 0 || available > total || free < 0 ||
      free >= total / 64 || free >= 128L * 1024) return false;
  // During launch, rely on normal critical-pressure reclaim. Afterwards,
  // advance reclaim only with low available memory or nearly exhausted swap.
  if (!booted) return false;
  const bool swap_tight = swap_total > 0 && swap_free >= 0 && swap_free <= swap_total / 20;
  return available < total / 5 || (swap_tight && available < total / 3);
}

// Linux allows raising oom_score_adj above the inherited value without CAP_SYS_RESOURCE,
// including when launchd itself has been protected at a negative score (e.g. -350).
constexpr bool should_raise_oom_adj(int current, int target) {
  return current < target;
}

// Stratify non-core guest processes so Android lmkd reclaims expendable extensions and
// helper apps (e.g. WidgetRenderer_*, *ViewService) before non-core daemons or user apps.
constexpr int guest_oom_score_adj(bool is_appex, bool is_app, bool is_helper_app) {
  if (is_appex) return 700;
  if (is_helper_app) return 550;
  if (is_app) return 150;
  return 350;
}

}  // namespace idroid::reclaim
