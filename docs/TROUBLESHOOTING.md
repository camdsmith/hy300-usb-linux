# Troubleshooting

[← Back to the front page](../README.md)

| What you see | What to do |
|---|---|
| Nothing happens when the stick goes in | [Plug it in again](#nothing-happens) |
| The projector went back to Android on its own | [A start was cut short](#a-start-was-cut-short) |
| A page of small text with a menu | [Don't pick anything](#a-page-of-small-text) |
| The wall stays dark | [Pull the stick out](#the-wall-stays-dark) |
| The desktop was there, then the lamp went off | [It got too hot](USING-IT.md#heat) |
| Wi-Fi says **Not connected** or **Not changed** | A password has 8 to 63 characters. Check the name and the password and try again. If it says the Wi-Fi did not start, wait a minute first. Is your keyboard not a US one? [Change the layout first](USING-IT.md#wi-fi) |
| A file `STICK-NOT-READY.txt` is on the desktop | [Open it and do what it says](#a-note-on-the-desktop) |
| The web browser takes ages to open | It is a small chip with 1 GB of memory. Half a minute to open is normal |

## Nothing happens

Give it a minute. Then pull the stick out and push it back in, twice if need be.

Android's updater only reacts at the moment a stick goes in, and only once it is running itself. It misses a stick that
was already in when the projector was switched on, or that goes in too early.

A stick that has started Linux before and now does nothing is most likely switched off. Look on it for
`txupdate-pending.zip`, and see [A start was cut short](#a-start-was-cut-short).

If a freshly written stick still does nothing after a few tries, yours is most likely
[a different version](../README.md#will-it-work-on-mine).

## A start was cut short

This is when you pulled the stick or switched off at any point before the desktop had been up for two minutes, or Linux
did not come up. The
stick then stays switched off and Android ignores it. To use it again:

1. Take the stick out, start Android and **leave it running for ten minutes**.
2. Put the stick in a computer, open the small partition (`HY300STICK`) and rename `txupdate-pending.zip` to
   `txupdate.zip`. (Windows may hide the `.zip`. If you see only `txupdate-pending`, rename it to `txupdate`.)

**Don't skip the ten minutes**, not even if you write the stick again or take another one. Android may have to repair its
own recovery software, and it does that in this time. A stick that is switched on makes the projector restart, and a
restart in the middle of that repair could leave a projector that no longer starts. A freshly written stick is switched
on from the start.

## The file is called `txupdate-stopped-...zip`

The stick refused to go on. `hy300-linux/stickboot-last.log` on the stick says why. Once that is sorted out, the same two
steps let you try again.

## A page of small text

This is Android's own recovery. It can appear when the stick has refused to go on, for example on the wrong board.

**Don't pick anything there: one entry erases your apps.** Take the stick out, switch the projector off at the wall and
on again, and Android is back.

## The wall stays dark

Have you just gone back to Android? Press the projector's power button once first. Have you
[installed Linux on the projector](INSTALLING.md)? Then it starts that wherever this page says Android.

The wall is dark for a while between the messages of a normal start. Give it eight minutes from when the stick went in:
if Linux cannot start its desktop, it gives up after five minutes of trying and restarts into Android by itself.

Still dark after eight minutes? Pull the stick out: that restarts the projector, into Android. If the wall is still dark
a few minutes later, switch the projector off at the wall and on again without the stick.

Either way, follow [A start was cut short](#a-start-was-cut-short) before you try again.

A TXCZ board with the older RK3326 chip would most likely do this every time. It has not been tried.

## A note on the desktop

If Linux could not make the stick ready for the next start, or could not put Android's own recovery back, it leaves a
file called `STICK-NOT-READY.txt` on the desktop. Linux itself is running fine. The note says which of the two it is and
what to do, and it goes away by itself once the problem is gone.

## Still stuck?

Open [an issue](../../../issues/new/choose). The form asks for what helps: what the projector was sold as, what happened,
and the stick's own notes.
