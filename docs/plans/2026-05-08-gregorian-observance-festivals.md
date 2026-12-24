# Gregorian Observance Festivals Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Add rule-based Gregorian observance festivals for Mainland China so Mother's Day and Father's Day display automatically each year.

**Architecture:** Mainland China holiday data continues to load statutory holidays and adjustment workdays from bundled or remote JSON. `MainlandCNProvider` adds calculated `.festival` occurrences for recurring Gregorian weekday rules, exposed through a separate holiday set so users can enable or disable these observance festivals independently. Existing resolver filtering keeps working because calculated records use the same `HolidayOccurrence` model.

**Tech Stack:** Swift 6, Foundation `Calendar`, XCTest, existing `HolidayProvider` and `CalendarDayFactory` pipelines.

---

### Task 1: Add The Holiday Set And Rule Generator

**Files:**
- Modify: `CalendarPro/Features/Holidays/MainlandCNProvider.swift`
- Modify: `CalendarPro/Features/Holidays/HolidayOccurrence.swift`

**Steps:**
1. Add a Mainland China holiday set id for commemorative festivals.
2. Add a calculated source case for Gregorian rules.
3. Generate Mother's Day as the second Sunday in May.
4. Generate Father's Day as the third Sunday in June.
5. Append calculated occurrences to JSON-loaded occurrences.

### Task 2: Keep User Preferences Compatible

**Files:**
- Modify: `CalendarPro/Settings/SettingsStore.swift`
- Test: `CalendarProTests/Settings/SettingsStoreTests.swift`

**Steps:**
1. Add the new holiday set id to explicit Mainland China holiday selections when loading old preferences that only knew `statutory-holidays` and `adjustment-workdays`.
2. Preserve explicit opt-outs for users who disabled all Mainland China holiday sets.
3. Verify persisted preferences are migrated once and remain stable.

### Task 3: Cover Calendar Behavior

**Files:**
- Test: `CalendarProTests/Holidays/MainlandCNProviderTests.swift`
- Test: `CalendarProTests/Calendar/CalendarDayFactoryTests.swift`

**Steps:**
1. Assert `2026-05-10` is generated as `母亲节`.
2. Assert `2026-06-21` is generated as `父亲节`.
3. Assert the calendar grid displays the generated festival badge text.
4. Assert disabling the commemorative set filters the generated festivals out.

### Task 4: Localize Settings Copy

**Files:**
- Modify: `CalendarPro/Resources/Localizable.xcstrings`

**Steps:**
1. Add the display name key for the new set.
2. Provide English and Simplified Chinese values.

### Task 5: Verify

**Commands:**
- `xcodebuild test -project CalendarPro.xcodeproj -scheme CalendarPro -destination 'platform=macOS' -only-testing:CalendarProTests/MainlandCNProviderTests`
- `xcodebuild test -project CalendarPro.xcodeproj -scheme CalendarPro -destination 'platform=macOS' -only-testing:CalendarProTests/CalendarDayFactoryTests`
- `xcodebuild test -project CalendarPro.xcodeproj -scheme CalendarPro -destination 'platform=macOS' -only-testing:CalendarProTests/SettingsStoreTests`
- `xcodebuild build -project CalendarPro.xcodeproj -scheme CalendarPro -destination 'platform=macOS'`

## 2026-12-24 扩充公历纪念日

中国大陆的「纪念节日」增加固定月日规则，保留按月内第几个星期几计算的规则。节日按公历日期逐年在本地生成。法定假期和补班继续用年度数据，纪念节日只提供名称。美国感恩节按 11 月第四个星期四生成。

月历副标题依次选取工作地区的法定节日正日或公众假期、传统农历节日、节气、公历纪念日和普通农历。调休与放假标记由工作地区的班休数据决定。同日其余公历纪念日保留在选中日摘要与悬停提示中。关闭农历时，可显示同日的公历纪念日。

旧设置首次加载时记录纪念节日迁移版本。`weatherProvider` 字段在纪念节日开关上线后加入，包含该字段的设置保留原有选择。更早的格式缺少该字段，且无法区分开关上线前的设置和早期版本中手动关闭的设置，沿用原有迁移规则。用户关闭最后一个节日集合时，保存全关状态以区分默认全开。

手动验收可将工作地区设为中国大陆，打开 2026 年 12 月并依次选择 24、25 日，核对月历与选中日摘要中的节日名称。关闭「纪念节日」并重启，核对名称隐藏且 2027 年元旦的班休标记仍正常。
