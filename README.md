<h1 align="center">
  <br>
  <img src="icons/icon.svg" width="128" height="128" alt="Anker Power icon">
  <br>
  Anker Power
  <br>
</h1>

<p align="center">
  <b>Native macOS app for the Anker Prime 250 W and 160 W chargers</b>
  <br>
  <sub>Shows what every port delivers and changes the settings of the charger, directly over Bluetooth or through the Anker cloud.</sub>
</p>

<p align="center">
  <a href="https://github.com/renaudallard/anker-power/releases/latest">
    <img src="https://img.shields.io/github/v/release/renaudallard/anker-power?label=version&style=flat-square&sort=semver" alt="Latest release"/>
  </a>
  <a href="https://github.com/renaudallard/anker-power/releases">
    <img src="https://img.shields.io/github/downloads/renaudallard/anker-power/total?style=flat-square&label=downloads" alt="Downloads"/>
  </a>
  <a href="https://github.com/renaudallard/anker-power/actions/workflows/build.yml">
    <img src="https://img.shields.io/github/actions/workflow/status/renaudallard/anker-power/build.yml?style=flat-square&label=build" alt="Build"/>
  </a>
  <a href="#install">
    <img src="https://img.shields.io/badge/macOS-26%2B-000000?logo=apple&logoColor=white&style=flat-square" alt="macOS 26 or newer"/>
  </a>
  <a href="./LICENSE">
    <img src="https://img.shields.io/github/license/renaudallard/anker-power?style=flat-square" alt="License"/>
  </a>
  <a href="https://www.paypal.me/RenaudAllard">
    <img src="https://img.shields.io/badge/PayPal-Donate-blue.svg?logo=paypal&style=flat-square" alt="PayPal"/>
  </a>
</p>

<p align="center">
  <a href="#supported-chargers">Chargers</a> &middot;
  <a href="#features">Features</a> &middot;
  <a href="#install">Install</a> &middot;
  <a href="#usage">Usage</a> &middot;
  <a href="#status">Status</a> &middot;
  <a href="#how-it-works">How it works</a> &middot;
  <a href="#support">Support</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/ports-dark.png"/>
    <img src="docs/ports-light.png" width="49%" alt="The ports of a 250 W charger with what they deliver, their timers and switches"/>
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/history-dark.png"/>
    <img src="docs/history-light.png" width="49%" alt="The power of the last 24 hours, by port"/>
  </picture>
</p>

---

> Unofficial. Not made, endorsed or supported by Anker.

## Supported chargers

| What this app does | Anker Prime 250 W, 6 ports (A2345) | Anker Prime 160 W, 3 ports (A2687) |
|---|:---:|:---:|
| **Connection** | Bluetooth or Anker cloud | Bluetooth |
| **Readings, device makers, power history** | yes | yes |
| **Port switches, timers, CPU temperature** | yes | yes |
| **Brightness and screen timeout** | yes | yes |
| **Schedules, charging modes, your own limits** | yes | no |
| **Clock, dial, compatibility, device models** | yes | no |
| **Tried on a real charger** | yes, see [Status](#status) | **not yet** |

The support for the 160 W charger was written from what other projects recorded on theirs. If you
have one, please [tell how it works](https://github.com/renaudallard/anker-power/issues).

Both have to be the version sold outside mainland China. Other chargers do not work.

## Features

| | |
|---|---|
| **Live readings** | Power, voltage and current of each port, with the total in the menu bar |
| **Device names** | Which phone, tablet or laptop is on a USB-C port if the charger recognizes it, or else its maker if known. The Charging tab lists all it can recognize |
| **Power history** | The power of the last 24 hours and the energy per day or month, for each USB-C port and the two USB-A ports together |
| **Port switches** | Turn USB-C ports on and off one by one, and the two USB-A ports together |
| **Timer and schedule** | Turn a port off after a while, or on and off at set times |
| **CPU temperature** | Turn chosen ports on and off by the temperature of your Mac, for a fan or to stop charging when it gets hot. If you like, this only turns a port on while a USB device of your choice is connected to the Mac, and turns a fan off when the device is gone |
| **Charging modes** | Automatic, port priority, dual laptop, low power or your own limits, which you can save under a name |
| **Fast charging protocols** | Turn PPS, UFCS and others on or off for each USB-C port in your own limits |
| **Compatibility** | The "Maximum compatibility" and "Identify devices" switches |
| **Display** | Brightness, screen timeout, clock format and direction of the dial |
| **Clock** | Show a clock when the display turns off, in one of three styles or on a picture of your own, at the hours and on the days you choose, and festive pictures during the holidays |
| **Names** | Call the charger and its ports what you like, only on your Mac |
| **Updates** | Tells you when there is a new version of this app, and installs it with one click |
| **No account needed** | Talks to the charger over Bluetooth, without cloud or Wi-Fi. Only the 160 W charger may want to know its owner |
| **Anker cloud** | If you prefer, talks to the 250 W charger over Wi-Fi and your Anker account instead |

Firmware updates, setting up Wi-Fi and the clock pictures that Anker offers are left to the
original app. So are the charging modes, the limits, the pictures, the language and the direction
of the screen of the 160 W charger.

## Install

Download the DMG from the
[latest release](https://github.com/renaudallard/anker-power/releases/latest)
and drag the app to Applications. It is for Macs with Apple silicon. For an Intel Mac,
[build the app yourself](#build-from-source).

The app is not notarized. macOS blocks it the first time you open it. Go to
**System Settings > Privacy & Security** and click **Open Anyway**.

When there is a new version, click **Update** in the window or in the menu. The app downloads it,
takes its place and starts again, which ends the connection to the charger for a moment. Versions
before 0.4.2 only open the download page. So does an app that you built for an Intel Mac, one that
runs from the disk image, and one that belongs to another user of the Mac.

## Usage

1. Open the app and allow it to use Bluetooth.
2. Choose your charger. The 250 W charger is listed as `A2345_` and four characters, the other one
   as Anker Prime 160 W and a part of its serial number.
3. Press the dial when the 250 W charger asks for it. It remembers your Mac afterwards.

The app connects to the same charger by itself from then on. Its only icon is in the menu
bar, not in the Dock. It stays there when you close the window, and its menu opens the window
again. **Help** in that menu leads to this page, the manual of the charger and the support of
Anker.

If the charger does not show up, close the Anker app on your phone, as the charger
may be busy with it.

The 250 W charger also ends the Bluetooth connection, and does not show up any more, once it is
connected to the servers of Anker over Wi-Fi. Either use the Anker cloud, or block the internet
access of the charger in your router, or at least port 8883, then unplug it for a moment. The
Anker app cannot control it from afar then.

The charger may take a while to turn a port on or off. The port says "waiting for the
charger" until it does.

All ports lose power for a few seconds when the charging mode or the limits change.
The app asks before it does that.

### Account of the 160 W charger

With newer firmware this charger only works well for the Anker account it was added to. As long
as you are not signed in, it may refuse your Mac, send no live readings or end the connection
about once a minute. **Sign In to Anker** is on the page that waits for the charger, and in the
menu at the top right of the window. Use the email and password of that account. What the next
section says about signing in counts here too.

### Anker cloud

This is only for the 250 W charger, as the other one has no Wi-Fi.

The charger is either on Bluetooth or in the cloud, so you choose one of them: **Use the Anker
Cloud** and **Use Bluetooth** are on the page that looks for the charger, and in the menu at the
top right of the window.

1. Add the charger to your account and to your Wi-Fi in the Anker app.
2. Click **Use the Anker Cloud** and sign in with the email and password of that account.
3. Choose your charger.

Signing in may sign you out of the Anker app on your phone. Your password only goes to Anker and
is not saved. The app keeps what it gets for it in your keychain until you choose **Sign Out of
Anker**. After an update of the app, macOS may ask whether it may use that entry; choose **Always
Allow**, or it asks again at the next start. Accounts of mainland China, which have no password,
do not work.

Your names, temperature rules and power history also show up in the cloud if you connect the
charger over Bluetooth with this version before you first use the cloud. Otherwise Bluetooth and
the cloud each keep their own. Pictures of your own for the clock only work over Bluetooth.

### Names

The clock button of a port opens its timer, its schedule if the charger has them, and a field for
its name. Rename the
charger in the menu at the top right of the window. The charger does not know these names, so
other apps do not show them.

### Power history

Open it with the chart button at the top of the window, or from the menu bar. It shows the average
power for every ten minutes of the last 24 hours, or the energy for each of the last 7 or 30
days and 12 months. Point at a bar to see its values.

The charger keeps no history itself. The app adds up the readings, so it only counts while
it runs, the Mac is awake and the charger is connected. This is what your devices get, the
charger draws a bit more from the wall.

### Your own limits

Choose Custom limits in the Charging tab, set the limits and click Apply. The button beside
a USB-C limit opens the fast charging protocols that port offers. Turning some off can help a
device that charges slowly. A low limit leaves fewer to choose from, and at most three of
PD 12 V and the PPS ranges can be on.

A port set to 0 W is off. With "Leave these limits when a port set to off is used", the charger
returns to the mode it had before when you charge something on such a port.

Save As keeps the limits, with their protocols, under a name on your Mac. They then show up
in the Charging tab, also in the other modes, where Use sends them to the charger.

### Your own picture on the clock

Turn on the clock in the Display tab and choose a picture. The app cuts it to the shape of
the display, makes it a bit darker so that you can read the time on it, and sends it to the
charger over Bluetooth. That takes a while, and choosing another style stops it.

The app keeps the last picture, so you can switch between it and the other styles. A picture
that you set with the original app stays until you choose something else, but only that app
can bring it back.

### Ports and CPU temperature

The Temperature tab has a switch for each port and two temperatures, one to turn the
port on and one to turn it off. Nothing happens until you choose two different ones.
On at 75 °C and off at 60 °C suits a fan. The other way round, the port turns off when
the Mac gets hot. Between the two the port stays as it is.

Either of them can be Never. The port then only turns off, or only turns on, when the Mac
gets as hot as the other temperature, and the app does not switch it back when it is cool.

A fan is of no use when the Mac is somewhere else, but over the Anker cloud the app can still turn
it on from there. To prevent that, set **Turn on only with** to something that is connected to the
Mac by USB when it is at its place, such as a screen or a hub. The rule then only turns the port on
while that device is connected, and turns it off about 15 seconds after the device is gone, however
hot the Mac is. If the Mac sleeps by then, the port turns off once the Mac is awake and reaches the
charger.

After that the rule leaves the port alone until the device is connected again. If you turn a fan on
yourself without the device, it stays on until the device is back and the Mac is as cool as you
chose, or until you turn it off. One that you turn on while the device is connected still turns off
when the device is gone. So does one that somebody turned off and on again elsewhere while the Mac
slept, as the app cannot see that.

If the fan stops because the screen goes to standby, choose a hub instead.

A rule that turns a port off when the Mac gets hot does that without the device too. It only needs
the device to turn the port on again.

The menu lists the USB devices that are connected now. A screen is only among them if it is also a
USB device, which one on HDMI is not. The app knows a device by its maker, model and serial
number. Many hubs have no serial number, and then any other of the same model counts too. macOS may
hide a device until you unlock the Mac or allow the device to connect.

The hottest spot of the processor counts, so the app may show much more than programs that
show an average. It can get to 100 °C and more when the Mac is busy.

This works while the app runs, the Mac is awake and the charger is connected. A rule goes
before the port switch, the timer and the schedule, unless it waits for its USB device, and
only counts for the charger you made it for. The port stays as it is when you turn the rule
off or quit the app.

## Status

The code that talks to the 250 W charger was tested with firmware 2.1.1.6, from a Linux
machine: connecting, the status and the live readings. The app was tried on a Mac with the
same charger: it connects, shows the status and switches ports. The Anker cloud was tried with
a real account and works. The power history, the clock and the other commands that change
settings were not tried on a charger yet. Reading the CPU temperature was tried on a Mac with an
M4 chip.

Nothing was tried on a 160 W charger yet. The tests use answers that other people recorded from
theirs, with firmware 1.5.1.2 as the app shows it. The app only sends it commands that these
projects use: the requests for the status and for live readings, brightness and screen timeout,
which one of them tried on a real one, and port switches and timers, which another one lists as
supported. Live readings may not start, as all of them also send the message that links the
charger to an account, which this app never does. The readings then come with the status every
eight seconds.

## Build from source

Needs Xcode 26 or newer.

```sh
sh build-app.sh              # arm64 app bundle (default)
sh build-app.sh x86_64       # x86_64 app bundle
swift test                   # run the tests
```

## How it works

| Component | Details |
|---|---|
| **Connection** | CoreBluetooth, one connection at a time. Reconnects when the charger comes back in reach, and waits longer after each failed attempt, up to about a minute. Gives up after three answers in a row that make no sense, or one while it waits for the dial. |
| **Anker cloud** | HTTPS for the login, then MQTT over TLS with a certificate that Anker gives to the account. The messages are the same as over Bluetooth. |
| **Encryption** | P-256 key exchange, then AES-128-GCM, with CryptoKit. The 250 W charger asks for a press on the dial before it accepts a new client. The 160 W charger gets the number of your Anker account if you signed in, or else a made up one. |
| **Readings** | The 250 W charger sends live values about once a second for ten seconds, so the app asks again every eight. In the cloud it asks every fifteen, with a pause between. The 160 W charger may only send them to its owner. The menu bar only follows every five seconds, as macOS takes long to draw it. |
| **Settings** | Stored on the charger. The app reads them as often as the readings and after every change, also when it was made on the charger or the phone. The 160 W charger goes on telling the ones it had when the connection began, so a change made on its screen only shows up after the next connection. |
| **Power history** | Kept on the Mac only, in `~/Library/Application Support/com.renaudallard.anker-power/history.json`. Saved every five minutes while the charger is connected, and when you quit. A file it cannot read is kept under another name. Daily totals stay until you quit the app and delete the file. |
| **Clock picture** | A JPEG of 480 x 200 pixels and at most 96 KB. Kept on the Mac beside the power history, in `clock.jpg`. |
| **CPU temperature** | Read every five seconds from the sensors of the processor, while a rule is on or the tab is open. The hottest one counts, averaged over six readings, and a port switches at most once a minute, or sooner when its USB device is gone. macOS has no public interface for these sensors, so a new Mac may not work. |
| **USB devices** | Looked up with IOKit together with the temperature. If that fails, a port that needs a device does not turn on. A device is gone after three lookups without it, so a short dropout does not count. The chosen device, with its serial number, is only kept in the settings of the app on your Mac. |
| **Updates** | Asks GitHub for the latest release when it starts and every 12 hours. It waits up to an hour for the network, and tries again an hour after a failure. Apart from the Anker cloud, the app uses the internet for nothing else. It installs nothing without a click. Then it downloads the zip file of the release, compares it with the checksum that GitHub gives for it, checks the signature and the version, and trades places with the new app in one step, so a failure leaves the old one as it is. All of this tells that the file is complete, not who made it. |
| **Ownership** | The app never sends the messages that link the charger to an Anker account or reset it. |

## Project structure

<details>
<summary>What is in which file</summary>

```
Sources/ChargerKit/
    Frame.swift          Packets and fragments
    Fields.swift         Values inside a message
    SessionCipher.swift  Encryption of messages
    Session.swift        Handshake and messages of one connection
    Clock.swift          Time and time zone for the charger
    ChargerModel.swift   What differs between the chargers
    Command.swift        What the app can ask of the charger
    ClockDisplay.swift   The clock on the display of the charger
    ClockPicture.swift   A picture for the clock and its way to the charger
    Limits.swift         Limits and protocols of the custom mode
    SavedLimits.swift    Limits with a name
    Report.swift         What messages from the charger mean
    Status.swift         Ports and settings of the charger
    Radio.swift          What is needed from Bluetooth or the cloud
    CloudRadio.swift     The way to the charger through the cloud
    CloudAccount.swift   The login of the user
    CloudAPI.swift       Login, chargers and certificate of the account
    CloudAccess.swift    What the cloud gives the app
    CloudEnvelope.swift  How messages travel in the cloud
    PasswordCipher.swift Encryption of the password
    MQTT.swift           Packets of the message server
    Charger.swift        Connection state for the user interface
    Thermostat.swift     Switching ports by temperature
    USBDevice.swift      A device that a port needs to turn on
    PowerLog.swift       Energy per ten minutes and per day
    History.swift        Recording and saving the energy
Sources/SMC/
    smc.c                CPU temperature from the sensors of the Mac
Sources/AnkerPower/
    AnkerPowerApp.swift  Windows and menu bar
    BluetoothRadio.swift CoreBluetooth connection
    Route.swift          Choice between Bluetooth and the cloud
    NetworkWire.swift    Encrypted connection to the cloud
    KeychainVault.swift  Keeps the login in the keychain
    SignInView.swift     Login to the Anker account
    ContentView.swift    Tabs, or the connection screen
    ConnectionView.swift Choosing and connecting to a charger
    PortsView.swift      Readings and switches
    TimesView.swift      Timer, schedule and name of a port
    ChargingView.swift   Charging mode and priority
    LimitsView.swift     Limits and protocols of the custom mode
    DeviceModels.swift   Names of the devices the charger recognizes
    TemperatureView.swift Ports that follow the CPU temperature
    CPUThermometer.swift The CPU temperature for the thermostat
    USBPorts.swift       The USB devices that are connected to the Mac
    DisplayView.swift    Display, clock and dial
    PictureFile.swift    Preparing and keeping the picture for the clock
    HistoryView.swift    Chart of the power and energy
    Names.swift          What the user calls the charger and its ports
    PortIcon.swift       Drawings of the USB-C and USB-A sockets
    Updates.swift        Looking for a newer version
    Installer.swift      Replacing the app with a newer version
    Labels.swift         Names and units
    Info.plist           App bundle metadata
icons/
    AppIcon.icon         Layered icon for macOS 26, opens in Icon Composer
    AppIcon.iconset      Classic icon in all sizes
    icon.svg             Source of the classic icon
    icon-small.svg       Simpler drawing for 16 and 32 pixels
    render.sh            Draws the classic sizes again, needs ImageMagick
docs/                    Pictures for this page
```

</details>

## Credits

The protocol was worked out from the original Android app and checked against a
charger. These projects helped a lot:

- [didim99/anker-prime-driver](https://github.com/didim99/anker-prime-driver)
- [Max-src/ha-anker-prime-charger](https://github.com/Max-src/ha-anker-prime-charger)
- [flip-dots/SolixBLE](https://github.com/flip-dots/SolixBLE), also for the recorded answers of a
  160 W charger
- [qzz0518/Charker](https://github.com/qzz0518/Charker)
- [LYJW131/anker-prime-desktop](https://github.com/LYJW131/anker-prime-desktop)

Which sensors belong to the processor comes from
[vladkens/macmon](https://github.com/vladkens/macmon) and
[exelban/stats](https://github.com/exelban/stats).

Anker and Anker Prime are trademarks of Anker Innovations.

## Support

This is unpaid work. If the app is useful to you:

<a href="https://www.paypal.me/RenaudAllard">
  <img src="https://img.shields.io/badge/PayPal-Donate-blue.svg?logo=paypal&style=for-the-badge" alt="Donate with PayPal"/>
</a>

A [report](https://github.com/renaudallard/anker-power/issues) of what works or does not is worth
just as much, most of all from someone with a 160 W charger.

## License

BSD 2-Clause. See [LICENSE](LICENSE).
