# uptime-probe

Generic external availability probe on GitHub Actions (every 10 minutes).

- Targets live only in the `TARGETS` repository secret (format in `check.sh`); logs show target numbers only.
- On a state change (ok → fail, fail → ok) it sends one Telegram message (`TG_TOKEN`, `TG_CHAT` secrets).
- Last state is kept in the Actions cache, so an outage produces one alert, not one every 10 minutes.
- A weekly keepalive re-enables the scheduled workflow (GitHub pauses schedules after 60 days without commits).
