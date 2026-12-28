# Changelog

All notable changes to CalendarPro will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.3.10] - 2026-12-28

### Highlights (en)
- Follow upcoming events in the menu bar and join meetings from an alert.
- Close the calendar and pick up an unfinished event or reminder from the top of the month view.
- Search Settings and review updates when you're ready. Restarts wait for unfinished edits and focus sessions.

### Highlights (zh-Hans)
- 在菜单栏查看日程倒计时，从提醒卡片一键入会。
- 收起月历后，可从月历顶部继续编辑未完成的日程或提醒事项。
- 在设置中搜索选项，方便时再查看更新。有未保存的编辑或正在专注时，更新会暂缓重启。

### Added
- Compare daily forecasts alongside event counts. Selecting a date in the forecast also selects it on the calendar.
- Choose a dot, countdown, or event title in the menu bar, and configure macOS event notifications.
- Search Settings with ⌘F, preview layout presets, and undo a layout change.

### Changed
- Pomodoro checks for calendar conflicts when you start, resume, or repeat a focus session. You can extend a break or start the next session from a notification.
- A dot on Settings now signals routine updates. About and Updates shows the version, download size, and last successful check. You can retry a failed check or opt in to background downloads and installation on quit.

### Fixed
- Event and reminder editors now close with the calendar. Calendar Pro keeps one unsaved draft in memory until you quit and asks before replacing it.
- Date and time pickers stay above the calendar, and you can click anywhere in a time slot to select it.
- Opening Settings from the menu or with Command–Comma now reuses the same window and leaves open confirmations in place. The menu follows the macOS language.
- Updates wait to restart while you have unsaved edits or an active focus session. Calendar Pro asks before discarding unsaved changes on quit.
- Build numbers now increase across both update channels. The release workflow verifies public downloads before offering them in the app.

## [0.3.9] - 2026-12-26

### Highlights (en)
- Filter and group reminders alongside the calendar.
- Compare up to three leave plans and spot scheduling conflicts.
- Preview Liquid Glass on macOS 26 or later. Classic stays the default.

### Highlights (zh-Hans)
- 在月历旁筛选和分组查看提醒事项。
- 同时对比最多三种拼假方案，查看与日程冲突的日期。
- 在 macOS 26 及以上版本预览 Liquid Glass，默认仍使用经典外观。

### Added
- Preview and switch to Liquid Glass on macOS 26 or later. Classic remains the default.
- Set up or repair Calendar Pro’s MCP configuration for Codex, Claude Desktop, and Cursor from Settings. Codex users can also migrate from the old Python proxy.

### Changed
- Open the Reminder List from the calendar footer to filter and group reminders in a side panel while you browse the calendar.
- The leave planner opens at the next available holiday, even if it falls next year. Compare up to three plans per holiday in a calendar grid, including leave days, total days off, and dates that conflict with timed events.

### Fixed
- Fix a startup error that prevented Codex from connecting directly to the MCP Bridge.

## [0.3.8] - 2026-12-25

### Added
- Set up MCP in three steps, choose which calendars and reminder lists to share, and copy the configuration for Codex, Claude Desktop, or Cursor. For other clients, copy the path to the bundled bridge.

### Changed
- The month grid now shows festivals in red and solar terms in teal so they stand out from lunar dates, even on days in adjacent months.

### Fixed
- Prevent unnecessary Keychain prompts when opening Smart Entry settings to check whether an API key is saved.

## [0.3.7] - 2026-12-24

### Added
- Show 11 more Gregorian festivals in the Mainland China calendar, including Christmas Eve and Christmas Day, even when annual holiday data is unavailable.

### Fixed
- Keep festival names visible alongside days off and make-up workdays, and show additional same-day festivals in the selected date summary.
- Keep Commemorative Festivals disabled after relaunch, including when all holiday sets are turned off.

## [0.3.6] - 2026-12-21

### Added
- See the current time in today's agenda, with highlights for ongoing events, due reminders, and the next item.
- Turn pasted text or a screenshot into event and reminder drafts with Smart Entry. Review and edit each draft before saving.
- Choose local recognition or configure an OpenAI-compatible or Anthropic service for Smart Entry.
- Connect an AI agent through the bundled MCP Bridge to search schedules, read details, and manage events and reminders. MCP is off by default. You choose which calendars and lists to share, whether to allow writes, and whether to allow two-step deletion.

### Changed
- Keep overnight events in chronological order and use the same end times in the agenda and timeline.

### Fixed
- Count weekly and monthly reminder occurrences correctly when a rule selects multiple weekdays, uses the last day of a month, or skips a month without the selected date.

## [0.3.5] - 2026-12-14

### Added
- Add optional global shortcuts, local time recognition, and title search across enabled calendars and reminder lists.
- Show a meeting card with join, conflict selection, link fallback, optional countdown, and title privacy controls.
- Add work region selection, cross-region scheduling hints, make-up day alerts, and holiday countdowns.
- Compare leave budgets, check timed conflicts, count workdays, copy a plan image, and confirm all-day placeholders in a chosen calendar.
- Add panel presets and module ordering, configurable Pomodoro durations, and a short focus option before events.
- Choose a list or a 24-hour timeline for the selected day.
- Show separate event and unfinished reminder markers, display exact counts for the month, and remember which markers are visible.

### Changed
- Request calendar and reminder permissions independently on demand and respect the system login item setting.
- Add compact and six-week display options. Make today, the selected date, and holiday ranges easier to distinguish, and link to related make-up workdays outside the grid.
- Redesign the reminders board with filters, grouped previews, and undo for completion.
- Streamline the event and reminder editor, keep the calendar and time zone visible, and let users review recognized times before saving.

### Fixed
- Fit the calendar popover to the current screen's available height when it opens.

## [0.3.4] - 2026-12-02

### Added
- include all 8 bank holidays for England and Wales in 2027, with Christmas Day and Boxing Day observed on December 27 and 28
- include all 11 US federal holidays for 2027 on their original calendar dates

### Changed
- add reproducible macOS UI checks for the 2027 UK and US holiday dates

## [0.3.3] - 2026-11-20

### Changed
- add Hong Kong 2027 public holidays, including the February 9 Lunar New Year substitute holiday

## [0.3.2] - 2026-11-19

### Fixed
- show all weather providers in the settings menu picker

## [0.3.1] - 2026-11-19

### Fixed
- distinguish localized and fixed weekday style options in menu bar settings
- keep menu bar settings previews aligned with the app language

## [0.3.0] - 2026-11-11

### Added
- add the published 2027 mainland China statutory holiday and adjustment-workday schedule
- validate official holiday notices daily and create or update a data pull request through GitHub Actions
- refresh holiday data on launch, wake, activation, and expiration while the app remains running
- distinguish cached, bundled, missing, and invalid holiday datasets in the calendar and vacation guide

### Changed
- use monotonic timestamp versions so same-day feed revisions are always recognized
- skip partial cross-year payloads until the target year's own official schedule is available
- skip payload downloads when the remote manifest and local cache are already complete
- validate all downloaded payloads before replacing cached holiday data
- fall back to bundled data when a cached payload cannot be read or violates provider constraints
- reflect background holiday refresh results and failures in the region settings page
- report remote refresh failures instead of presenting a fallback cache as unchanged data

## [0.2.9] - 2026-11-03

### Added
- choose an app time zone for the menu bar, calendar, events, and reminders
- display current UTC offsets and filter time zones by offset

### Fixed
- retry transient failures while stapling notarized release packages

## [0.2.8] - 2026-10-30

### Added
- support editing calendar events across multiple days

### Fixed
- prevent event detail panel sizing feedback and repeated layout work

## [0.2.7] - 2026-10-19

### Added
- switch between day and overview event views
- browse all events in a bidirectional, paginated list
- add collapsible upcoming events and reminders boards
- customize board behavior, calendar filters, and row colors in dedicated settings pages

### Fixed
- keep the popover within screen bounds and reset expanded sections on reopen
- handle empty states, paging boundaries, and overlapping event requests
- show reminder titles and completion colors correctly

## [0.2.6] - 2026-10-15

### Added
- compact all-day events

### Fixed
- pin all-day events while scrolling

## [0.2.5] - 2026-10-08

### Added
- unify solar and lunar dates with holiday metadata in the selected-date summary

### Fixed
- correct Chinese lunar cyclical year names

## [0.2.4] - 2026-10-02

### Changed
- add event indicator text color plan

### Fixed
- distinguish sidebar selection from keyboard focus
- preserve text tint with event indicators
- highlight traditional lunar festivals

## [0.2.3] - 2026-07-27

### Added
- add standalone statistics window
- create items from timeline double-click

### Changed
- design timeline double-click creation
- add 0.2.2 release entry [skip ci]

### Fixed
- limit response scope prompt to recurring invites

## [0.2.2] - 2026-07-16

### Added
- render real-height event timeline

### Changed
- supersede compact timeline design
- plan real-height event timeline
- design real-height event timeline
- add 0.2.1 release entry [skip ci]

## [0.2.1] - 2026-07-03

### Added
- render overlapping events side by side in popover

### Fixed
- surface overlapping date metadata in calendar
- distinguish holiday break subtitles

## [0.2.0] - 2026-06-22

### Added
- add 7Timer civillight weather provider
- add wttr.in weather provider
- filter unsupported Open-Meteo thunderstorm and hail codes

### Fixed
- suppress Open-Meteo hail codes without thunderstorm precipitation evidence

## [0.1.9] - 2026-06-22

### Added
- add weather-aware visual styling
- add weather detail window
- show pomodoro style previews in picker
- add pomodoro display to menu bar settings
- add weather display formats

### Changed
- add .codegraph to gitignore

### Fixed
- cancel stalled weather refreshes
- avoid AppKit layout reentry when sizing panels
- use consistent pie symbol size in pomodoro suffix
- preserve emoji color in menu bar text rendering
- include pomodoro suffix in settings preview
- bring settings window above all other windows

## [0.1.8] - 2026-06-17

### Added
- add QWeather provider support with platform switching
- add QWeather setup guidance in settings UI

### Changed
- add MIT license
- add 0.1.7 release entry [skip ci]
- remove empty weather provider keys
- update README to reflect v0.1.7 features and project structure

### Fixed
- store QWeather key without keychain
- avoid AppKit layout reentry when sizing event detail and vacation guide panels

## [0.1.7] - 2026-05-18

### Added
- compact event indicator dots

### Changed
- refine calendar visual hierarchy
- refine calendar day emphasis

## [0.1.6] - 2026-05-14

### Added
- add phase end reminders
- add timer settings and statistics

### Changed
- refine calendar menu hierarchy

## [0.1.5] - 2026-05-08

### Added
- add gregorian commemorative festivals
- replace DatePicker with custom date and time pickers
- show calendar colors in event cards
- add upcoming event indicator dot on menu bar
- support editing and deleting calendar items
- add calendar item creation
- add expandable weather details

### Fixed
- show participation scope prompt in detail window
- preserve calendar colors in event indicator
- show recurring reminders on occurrence dates
- stabilize item composer and reminder filtering
- sync selected date after cross-day wake

## [0.1.4] - 2026-05-06

### Added

- replace DatePicker with custom date and time pickers
- show calendar colors in event cards
- add upcoming event indicator dot on menu bar
- support editing and deleting calendar items
- add calendar item creation
- add expandable weather details
- add detailed weather metrics and city search
- support date-aware forecasts for selected calendar dates
- add current weather display with location fallback

### Fixed

- show participation scope prompt in detail window
- preserve calendar colors in event indicator
- show recurring reminders on occurrence dates
- stabilize item composer and reminder filtering
- sync selected date after cross-day wake
- dismiss popover when joining a meeting
- optimize refresh scheduling and stale state handling
- prevent stale weather when switching dates

## [0.1.4-beta.1] - 2026-04-29

### Added

- add upcoming event indicator dot on menu bar
- support editing and deleting calendar items
- add calendar item creation
- add expandable weather details

### Fixed

- show recurring reminders on occurrence dates
- stabilize item composer and reminder filtering
- sync selected date after cross-day wake

## [0.1.4-beta.0] - 2026-04-24

### Added

- add current weather display with location fallback
- support date-aware forecasts for selected calendar dates
- add detailed weather metrics and city search
- add text styling and unpadded formats
- default menu bar text to bold
- show active item position in header
- unify refresh coordination

### Fixed

- dismiss popover when joining a meeting
- optimize refresh scheduling and stale state handling
- prevent stale weather when switching dates
- sync settings preview with live rendering

## [0.1.3] - 2026-04-22

### Added

- add locale-aware formatting and US/UK holidays
- localize settings and detail views
- finish user-facing copy cleanup
- add in-app language switch
- add participation status UI and responses
- expand meeting platform support
- show semantic metadata in event cards
- add cancelled event styling in timeline and detail view
- add 2021-2025 regional holiday data
- add vacation guide panel
- add teams join and chat actions
- unify refresh coordination
- add text styling and unpadded formats
- default menu bar text to bold
- show active item position in header

### Changed

- update README with schedule details and images

### Fixed

- default app language to chinese
- draw now marker through active card
- enable automatic update checks by default
- use template image to fix faded text on inactive displays
- reset to today after 30 seconds
- adjust top calendar navigation layout
- show source account in detail views
- show vacation guide year without digit grouping
- use yellow border for selected and hovered days
- reduce auxiliary panel transparency
- improve almanac strip readability
- remove teams chat action
- hide response state for read-only invites
- sync settings preview with live rendering

## [0.1.2] - 2026-04-09

### Changed

- update README with theme images, overview, and Chinese theme names

### Fixed

- prevent app exit and crash when closing settings

## [0.1.2-beta.0] - 2026-04-08

### Fixed

- prevent app exit and crash when closing settings

## [0.1.1-beta.2] - 2026-04-05

### Fixed

- align minute refresh to wall-clock boundary to prevent menu bar clock lag
- add system clock change notification for immediate menu bar resync
- restore manual settings window for reliable opening in menu bar app
- default update channel to stable

### Added

- add chineseFull date format (yyyy年MM月dd日)

## [0.1.1-beta.1] - 2026-04-04

### Added

- add stable and beta channel switching

### Fixed

- deliver system notifications on the main queue

## [0.1.1-beta.0] - 2026-04-02

### Added

- add Chinese almanac (宜忌) display in popover
- add weekend highlight with settings toggle
- use Chinese weekday symbols in calendar grid
- add week start day picker UI
- support solar terms in calendar
- support selecting detail text
- unify events visibility controls
- add dynamic height adjustment for event detail window
- add current-time event timeline
- enhance today cell styling with golden badge and background
- add PopoverDidClose notification listener and check on appear
- send PopoverDidClose notification when popover closes
- add lastClosedTime tracking and auto-reset logic to ViewModel
- add PopoverDidClose notification name

### Changed

- add design plans for removing weather feature
- add tyme dependency and update Xcode project settings
- add unified events settings design
- update appcast URLs to use raw.githubusercontent.com
- extract appcast feed URL logic for testability
- add project README
- add implementation plan for auto-reset-to-today
- add auto-reset-to-today feature design
- add 0.1.0 release entry [skip ci]

### Fixed

- prevent status item disappearance on display changes
- redesign current time marker layout
- simplify selected-day header summary
- place now marker by displayed time
- center resizable window on active screen
- position settings window near popover instead of screen center
- make entire button area clickable in footer buttons
- rebalance settings window layout

## [0.1.1] - 2026-04-08

### Added

- default launch-at-login to enabled on first launch
- add stable and beta channel switching
- add Chinese almanac (宜忌) display in popover
- add weekend highlight with settings toggle
- use Chinese weekday symbols in calendar grid
- add week start day picker UI
- support solar terms in calendar
- support selecting detail text
- unify events visibility controls
- add dynamic height adjustment for event detail window
- add current-time event timeline
- enhance today cell styling with golden badge and background
- add PopoverDidClose notification listener and check on appear
- send PopoverDidClose notification when popover closes
- add lastClosedTime tracking and auto-reset logic to ViewModel
- add PopoverDidClose notification name

### Changed

- reduce event timeline spacing for compact layout
- add design plans for removing weather feature
- add unified events settings design
- update appcast URLs to use raw.githubusercontent.com
- extract appcast feed URL logic for testability
- add project README
- add implementation plan for auto-reset-to-today
- add auto-reset-to-today feature design

### Fixed

- open Calendar.app via bundle identifier instead of calshow: URL scheme
- restore manual settings window for menu bar app
- align minute refresh to wall-clock boundary, add clock-change resync, and add chineseFull date format
- default update channel to stable
- deliver system notifications on the main queue
- use Xcode 26.3 for Swift 6.2 support
- use Xcode 16.4 for Swift 6.2 support
- prevent status item disappearance on display changes
- redesign current time marker layout
- simplify selected-day header summary
- place now marker by displayed time
- center resizable window on active screen
- position settings window near popover instead of screen center
- make entire button area clickable in footer buttons
- rebalance settings window layout

## [0.1.0] - 2026-03-31

### Added

- add Sparkle auto-update support and About settings page
- add app icon from calendar-pro.png
- show reminder detail panel on click with content-adaptive sizing
- open reminder in Reminders.app on click
- enhance event detail window with meeting join, attendees, and collapsible notes
- add MeetingLinkDetector for meeting URL extraction
- add configurable lunar display style (day/monthDay/yearMonthDay)
- auto-refresh on external calendar/reminder changes
- enable GitHub-hosted remote holiday feed
- add launch-at-login toggle to general settings
- 菜单栏样式下拉选项显示实时预览
- add year and month picker panels with clickable header
- add checkbox toggle to mark reminders as complete
- auto-scroll event list to ongoing or next upcoming item
- support chinese date format in menu bar
- open event detail in separate window
- improve popover interaction handling and event selection
- add reminders permission description and entitlement
- add CalendarItem enum to unify events and reminders
- add reminders fetching support to EventService
- add reminders settings UI to EventsSettingsView
- display menu bar icon on all screens
- integrate EventService and EventListView into calendar popover
- add date selection interaction to CalendarGridView
- create EventListView for event list display
- create EventCardView for event display
- create EventService for EventKit access
- add event and reminders settings to MenuBarPreferences
- add EventKit permission descriptions
- add today button, improve holiday styling
- add toolbar with settings and quit buttons

### Changed

- redesign settings with custom sidebar and summary cards
- replace TabView with NavigationSplitView sidebar layout
- restructure settings layout with ScrollView and grouped sections
- move lunar format selection to display tokens section
- simplify status bar and improve notes display
- improve event detail window styling
- simplify calendar groups sorting logic
- group calendars by source
- inject EventService via AppDelegate for shared instance
- remove redundant 'showsSeconds' toggle control

### Fixed

- simplify Settings scene and remove deprecated lunarDisplayStyle test param
- default notes to expanded and fix background card sizing
- prevent double event detail window close on popover dismiss
- close event detail window before closing popover
- hide style picker for lunar and holiday tokens
- remove duplicate style option for time token
- correct timer granularity when time style is full
- remove thousand separator from year display in month picker
- show lunar text for months crossing year boundaries
- scroll to last event when no future events today
- sort items by time-of-day instead of full date
- group same-time events into one card and add scroll to prevent overflow
- show lunar text instead of badge for working adjustment days
- align event detail window with popover content top
- fix reminders not showing in event list
- constrain event detail window height to screen bounds
- fix notes not fully displayed in event detail
- avoid clipping holiday badges
- avoid reminder fetch crash on launch
- menu bar style changes not reflecting immediately
- load events immediately after calendar authorization granted
- bring settings window to front when clicking settings button
- auto-grow popover height based on content, add max height for event list
