# Calorie Coach

An iPhone app for tracking food, workouts, and sleep, with an AI coach you can chat with.

## Features

- **Coach chat**: describe a meal or send a photo, and the coach estimates calories and macros and logs them for you. Workouts can be logged the same way.
- **Log**: a monthly calendar plus day pages with meals, workouts, and sleep. Entries can be added, edited, or deleted by hand.
- **Weekly summaries**: goal checklist (calories, protein, carbs, fat, gym sessions, sleep), a daily calorie chart, averages, and coach feedback on the week.
- **Sleep**: read from Apple Health and compared with your nightly goal.
- **Goals**: daily calorie and macro targets, plus weekly gym and sleep goals, all set in Settings.

## Requirements

- Xcode with the iOS 18 SDK or later
- iPhone or Simulator running iOS 18+
- An Anthropic API key for the coach (stored in the iPhone's Keychain)

## Getting started

1. Open `CalorieTracker.xcodeproj` in Xcode.
2. Pick a simulator or your iPhone as the run destination and press **⌘R**.
   - For a physical iPhone, set your Team under **Signing & Capabilities** and turn on Developer Mode on the phone.
3. In the app, open **Settings**, paste your API key, and tap **Test connection**.
4. Allow Apple Health access when asked to see your sleep.

## Project structure

```
CalorieTracker/
├── Models/      SwiftData models, goals, and daily/weekly stats
├── Services/    API client, coach logic, Keychain, Apple Health sleep
└── Views/       Chat, Log (calendar, day, week, editors), Settings
```

Built with SwiftUI, SwiftData, Swift Charts, and HealthKit.
