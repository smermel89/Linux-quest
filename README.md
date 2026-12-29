# Linux Quest

A game that teaches the Linux terminal. Kids can play it on one computer or in
a web browser. The newest build is the file with the highest number.

## I want to...

**Play on this computer**

```sh
bash linux-quest-21.sh
```

**Let kids play in a browser** (as root, on the game server)

```sh
bash linux-quest-21.sh setup    # once, and again for every new build
quest open                      # closes itself after 2 hours
quest status                    # address, room code, who's playing, is it safe
quest close
```

**See everything it can do:** `quest help`

**Update to a new build:** download the new file, then run its `setup`. Players'
progress is kept. If web access is open, players have to reload.

**Go back to the build before:** run `setup` from the older file. That also
brings back its weaker protection, so don't leave it open for long.

## How web access is kept safe

- **Room code:** random, like `sunny-brave-otter-4821`, one of over 2 billion.
- **Wrong codes:** counted for everyone together, so reloading doesn't give more
  tries. After 60 in 10 minutes, new players wait. Kids already playing aren't
  affected. `quest roomcode` makes a new code and ends the wait.
- **Tunnel:** has its own account that can't do anything else on the server.
- **Home network:** the game and the tunnel can't reach it, except to look up
  names (DNS). If that block can't be put in place, web access won't open.

Someone could still type wrong codes on purpose to keep new players out. If that
happens, add a Cloudflare rate limit or Cloudflare Access in front of the site.

## Test it

```sh
sudo bash tests/web-access-test.sh    # on a throwaway machine, not the game server
```

## To review

Only Scott ticks these. New in build 21:

- [ ] `setup` finishes on the real server, and `quest status` says "Home network : blocked for the game and the tunnel"
- [ ] The site opens through your own domain, and the game plays as before
- [ ] The site opens with a free test address (after `quest tunnel-clear`), if you still use those
- [ ] The new room code is easy enough for the kids to read and type
- [ ] A wrong code is refused, on a phone and a computer
- [ ] Progress from before the update is still there
- [ ] After a reboot with `quest open forever`, the site comes back and `quest status` still says blocked
- [ ] No other website uses the same Cloudflare tunnel as Linux Quest
- [ ] Your choice: is a pause after 60 wrong codes in 10 minutes right for your class size?
