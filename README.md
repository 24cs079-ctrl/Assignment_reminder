# Classroom Reminder

A Flutter Android app that connects to Google Classroom, lists your pending assignments, and sends local notifications before their due dates so you never miss a deadline.

## Features

- **Google Sign-In Integration:** Securely authenticates with your Google account using OAuth 2.0.
- **Pending Assignments Dashboard:** Fetches and displays coursework directly from the Google Classroom API, along with quick links to open assignments.
- **Smart Deadline Reminders:** Automatically parses UTC due dates from Google Classroom and schedules local notifications **24 hours** and **2 hours** before each deadline.
- **Manual Refresh:** Pull or tap the refresh icon anytime to sync the latest assignments.

## Tech Stack

- **Framework:** Flutter (Dart)
- **Authentication:** `google_sign_in`
- **Networking:** `http` (Google Classroom API)
- **Notifications & Timezones:** `flutter_local_notifications`, `timezone`
- **External Links:** `url_launcher`
- **CI/CD:** GitHub Actions (`.github/workflows`)

## Setup & Installation

1. **Clone the repository:**
   ```bash
   git clone [https://github.com/24cs079-ctrl/Classroom-remainder.git](https://github.com/24cs079-ctrl/Classroom-remainder.git)
   cd Classroom-remainder
