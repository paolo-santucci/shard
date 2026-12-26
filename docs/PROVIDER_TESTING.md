# Testing YouTube and Instagram on a real desktop

What to try by hand, and what to expect. Nothing here has been run against the live services yet: development used synthetic fixtures and a local server that imitates them. The gates stay as recorded in [PROVIDER_GATES.md](PROVIDER_GATES.md) until these steps are done and their results written down.

Never put a token or an API key in an issue, a log, a screenshot or a chat.

## Before starting

- Build and start: `bash scripts/bootstrap.sh`, then `cd apps/reader && flutter run -d linux`.
- A running, unlocked system keyring (GNOME Keyring or KWallet's Secret Service) is required for Instagram.
- Video files from Instagram are normally H.264. Fedora does not install an H.264 decoder by default. `gst-inspect-1.0 | grep -i 264` should list a decoder (for example `openh264dec` or `avdec_h264`). Without one the player shows a message that names H.264. The decoder is the user's choice to install: Fedora's `gstreamer1-plugin-openh264` package (Cisco repository) or a fuller build from RPM Fusion. Neither was tested here.

## YouTube

No account is needed.

1. **Add** (`+`): paste a channel address such as `https://www.youtube.com/channel/UC…`, with or without `https://`, `/videos` or `?si=…`, or the bare channel ID. A handle (`@name`) needs your own YouTube Data API key; the channel ID does not. Copy the ID from the channel page: *Share channel*, *Copy channel ID*.
2. Expected: the latest videos (the public feed has about 15), Shorts marked, descriptions with their line breaks.
3. Open a video and choose **Play video**. Expected: the official player, no autoplay. Error 153 means the client identity was refused: record it for SP-02.
4. Play for a minute, close and reopen: playback restarts near the same point. Watch to the end and reopen: it restarts from zero.
5. Minimise the window while playing, restore it and choose **Reload**.
6. Try a video whose owner forbids embedding: a clear message and **Open external browser**.
7. "Watch on YouTube" inside the player opens the external browser and keeps the player.

Transcripts stay unavailable: the official endpoint needs permission to edit the video.

## Instagram

The connection uses only Meta's official API with your own account and your own Meta app. Personal (non-professional) accounts are not supported by that API.

| | Only my account | Other public professional profiles too |
|---|---|---|
| Choice in the dialog | Only my account | Also other public professional profiles |
| Account | Professional (Business or Creator, free) | Professional, linked to a Facebook Page |
| API product | Instagram API with Instagram login | Instagram API with Facebook login |
| Permissions | `instagram_business_basic` | `instagram_basic`, `instagram_manage_insights`, `pages_show_list`, `pages_read_engagement` |
| Reads | Your posts and stories | Posts of professional profiles, your own stories |

If your role on the Page comes from Business Manager, `ads_read` or `ads_management` may also be required.

1. In Instagram, switch the account to professional.
2. At `developers.facebook.com/apps` create an app, add the Instagram product and generate a token for your own account. An app used only by its owner should not need App Review.
3. In Shard: **Settings**, **Instagram (experimental)**. Choose the access, paste the token, confirm and connect. The token goes only to the system keyring. App Dashboard tokens last about 60 days; other tokens can last one hour.
4. Add a profile address (`instagram.com/name`). Expected: the latest 25 posts at most, with photos, carousels and Reels.
5. Open a carousel and use the arrows; open a Reel and choose **Play video**. Media addresses expire: refresh the profile if one stops working.
6. Publish a story and open **Stories**: it is listed until 24 hours after publication and never written to disk.
7. In the profile menu try **Hide Reels**. Export a post to Obsidian.
8. Disconnect: the token is removed; posts already read stay until you remove the profile.

Not available through the official API, so not attempted: other people's stories, private or personal profiles, live and reshared stories, videos with licensed audio (Shard links to the original).

## Recording results

For each step note the date, Fedora release, session type (Wayland or X11), result and any error code, without names, tokens or addresses of private content. Update SP-02 to SP-07 in [PROVIDER_GATES.md](PROVIDER_GATES.md).
