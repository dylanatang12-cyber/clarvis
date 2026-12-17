# How to install Clarvis (the easy way)

You don't need to know anything about coding. Just follow these steps.

**You need:** a Mac and a paid Claude plan (Pro or Max) from [claude.ai](https://claude.ai).

## Step 1: Open Terminal

1. Press **Command (⌘) + Space** on your keyboard. A search bar appears.
2. Type **Terminal**.
3. Press **Enter**. A window with text appears. That's Terminal.

## Step 2: Paste this and press Enter

Copy this whole line (click the copy button on the right of the box):

```bash
curl -fsSL https://raw.githubusercontent.com/dylanatang12-cyber/clarvis/main/setup.sh | bash
```

Click inside the Terminal window, press **Command (⌘) + V** to paste, then press **Enter**.

## Step 3: Follow what it says

The installer explains each step as it goes. The main things:

- **A web page opens.** Sign in to your Claude account there, then go back to Terminal.
- **It asks for a password.** Type the password you use to unlock your Mac. **Nothing shows up while you type.** That's normal. Press Enter when you're done.
- **Your Mac shows "Allow?" pop-ups.** Click **Allow** on all of them.
- Wait until it says **All done**.

## Step 4: Try it

Say out loud: **"Claude, what time is it?"**

## Something went wrong?

| Problem | Fix |
|---|---|
| Clarvis doesn't answer | Open Terminal, type `claude`, press Enter and sign in again. Then quit Clarvis from the menu bar and reopen it. |
| Clarvis doesn't hear you | System Settings → Privacy & Security → Microphone → turn Clarvis on. Also check System Settings → Sound → Input. |
| The installer showed red text | Take a screenshot and send it to whoever gave you Clarvis. Running the command again is safe. |
