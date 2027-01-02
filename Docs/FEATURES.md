# SplitBar feature reference

This reference describes SplitBar 2.1.2. See the [README](../README.md) for installation and default shortcuts.

| Feature | Current behavior |
| --- | --- |
| Window placement | Halves, quarters, thirds, two-thirds layouts, and custom layouts. Automatic group placement supports two windows, three windows, and a three-window T shape. |
| Shared dividers | Drag a divider to resize adjacent windows. A straight three-window split can borrow space from a farther window when the nearest window reaches its minimum. |
| Covered dividers | The handle fades in place as another window approaches. SplitBar also suppresses dividers during Dock restores and checks their visibility when the animation settles. |
| Resize mode | Choose live resizing or a preview guide that applies the layout on release. Option temporarily disables ratio snapping during a drag. |
| Divider actions | Swap the selected windows, restore a 5:5 ratio, rotate their split, or restore an earlier arrangement. A T split can unfold into three windows arranged in one row or column. |
| Size limits | Automatic placement fits window minimums when possible. The group policy controls fallback or reducing the number of windows. Gaps start at 2 pt with no outer margin and can shrink when needed for a fit. |
| Edge snapping | Configure snap zones, their commands, sensitivity, and delay. Hold Control to skip edge snapping. |
| Green button menu | An optional placement menu appears over the window's green button. |
| Displays | Transfer windows to another display and optionally orient thirds for portrait screens. |
| Menu bar and login | Hide the icon from **More → Hide Menu Bar Icon**. Reopen SplitBar from Finder or Spotlight to restore the icon in **Settings → General**. Login launch is configured per Mac. |
| Appearance | Choose an accent, Dark Mode accent behavior, handle dimensions, and preview opacity. The settings sidebar follows the selected accent. |
| Per-app controls | Exclude apps from management or auto-hide dividers for selected apps. |
| Settings sync | Sync the settings file through a user-selected iCloud Drive folder. Configure permissions and login items on each Mac. |

SplitBar relies on the window controls exposed by each app through macOS Accessibility. Full-screen, minimized, or fixed-size windows and some panels are excluded.
