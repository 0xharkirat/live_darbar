# YouTube live

This branch says which of SGPC's YouTube streams are live now.
The Live Darbar app reads it, and opens the live kirtan video, or else the live katha video.

Do not edit it by hand.
A GitHub Actions job writes it. GitHub is asked for a run every 5 minutes, but starts only some of them.
The job is `.github/workflows/youtube-live.yml` on the `main` branch, and it runs `tool/youtube_live_check.dart`.

## Files

- `live.json`: the last check.
  - `checkedAt`: when the check ran, in UTC.
  - `channelId`: SGPC's channel, "SGPC, Sri Amritsar" (`UCYn6UEtQ771a_OWSiNBoG8w`).
  - `live`: the streams that are live, kirtan first, then katha, then audio.
    Each has `videoId`, `kind`, `title`, `url`, and `startedAt` when YouTube gives it.
    The list is empty when nothing is live.
- `events.jsonl`: 1 line each time a stream starts or ends, with the time of the check that saw it.
  It is the record of what SGPC streamed, and when.
  It keeps the last 5,000 lines.
- `alert.json`: when the job last failed a run to tell the owner. It appears only after an outage.

## Kinds

- `kirtan`: kirtan from Sri Harmandir Sahib, with video.
- `katha`: the Hukamnama Katha from Gurdwara Sri Manji Sahib, with video.
- `audio`: audio only, with a still picture.
  SGPC runs it between the video streams.

The kind comes from the title. SGPC writes "(Audio)" in the audio stream's title, and "Katha" in the katha's.

## How a stream is believed

1. YouTube's Data API lists the stream in the newest uploads of SGPC's channel.
2. The API says that the stream is on SGPC's channel, and that it is live now.

When the job cannot read an answer, it writes nothing.
It never writes "nothing is live" when it could not check.
The branch then keeps the last good answer, and `checkedAt` grows old.
The app trusts `live.json` for 20 minutes after `checkedAt`, and then falls back to its timetable.
A run fails, and GitHub emails the owner, when the last good answer is 1 hour old or there is none, and then each 6 hours.

The branch holds 1 commit, which each run replaces.

## The API key

The job needs the repository secret `YOUTUBE_API_KEY`.
To make or replace the key:

1. Turn on **YouTube Data API v3** in the Google Cloud project `live-darbar-a29ee`.
2. Create an API key that is restricted to **YouTube Data API v3**.
3. Copy the key, and then save it: `pbpaste | gh secret set YOUTUBE_API_KEY && pbcopy < /dev/null`.
4. Delete the old key.
