# Power-cycle the test board with a Shelly

Optional. With `HW_SHELLY` set, `make hw`, `make hw-full` and `make hw-test` switch the board off
and on before the serial capture starts. Without it nothing changes.

Use a Shelly **plug**. In-wall modules with screw terminals need mains wiring. Only the board's
power supply goes into it: not the laptop, not the network switch.

## 1. First setup, over the Shelly's own Wi-Fi

This works anywhere, also at an event. Do not join a Shelly to a public network: whoever reaches
it can switch the board. The laptop has no internet over Wi-Fi meanwhile; USB tethering helps.

```sh
nmcli dev wifi list --rescan yes | grep -i shelly
nmcli dev wifi connect "<shelly-ssid>"
```

Open `http://192.168.33.1` and set, in this order:

1. a password for the access point (it is open when new); keep the access point enabled
2. a login password for the device
3. cloud: off; power-on default: on

Connect again with the new password. The Shelly must not become the route to the internet:

```sh
nmcli con delete "<shelly-ssid>"
nmcli --ask dev wifi connect "<shelly-ssid>"
nmcli con modify "<shelly-ssid>" ipv4.never-default yes ipv6.never-default yes connection.autoconnect no
nmcli con up "<shelly-ssid>"
```

At home, join it to the home Wi-Fi instead, update its firmware and give it a fixed address.

## 2. Tell the harness

Login file, outside the repo. The user is always `admin` on Gen2 and newer:

```sh
install -m 600 /dev/null ~/.config/kernel-test-shelly.netrc
$EDITOR ~/.config/kernel-test-shelly.netrc
# machine 192.168.33.1 login admin password <password>
```

`local.mk` in the clone that runs `make hw`:

```make
HW_SHELLY       := 192.168.33.1
HW_SHELLY_NETRC := $(HOME)/.config/kernel-test-shelly.netrc
```

## 3. Check it

```sh
make hw-power-cycle     # with a lamp first, then with the board
```

The board's LEDs must go dark. If they do not, raise `HW_SHELLY_OFF_SECS` (default 5): the power
supply needs longer to drain, or the USB serial adapter feeds the board through its data pins.

`make hw HW_SHELLY=` runs once without the Shelly.

While the Shelly is only on its own Wi-Fi, the laptop must be connected to it when the board test
starts, or the run stops there. It can leave again once the log says `board power is off`.
The report is committed to the data repo also without internet.
