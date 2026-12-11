# TECNO KM5-এ probe.sh চালানো — Phase 0 (Prime-এর জন্য)

> **কাজ:** শুধু তথ্য সংগ্রহ (Read-Only)। এই স্ক্রিপ্ট ফোনের কোনো সেটিং বদলায় না,
> কোনো ফাইল লেখে না — শুধু `/sdcard/Download/prime_game_turbo/`-তে নিজের
> আউটপুট বান্ডেল বানায়। বান্ডেলে কোনো ব্যক্তিগত তথ্য নেই (IMEI, serial,
> Android ID, MAC, ফোন নম্বর — কিছুই নেই), তাই নিশ্চিন্তে পাঠাতে পারো।

---

## ১. probe.sh ফোনে নেওয়া

Muse চ্যাটে `probe.sh` ফাইলটা পাঠাবে — সেটা **Download** ফোল্ডারে সেভ করো।
তারপর Termux খুলে রুট শেলে নাও (KernelSU temporary root চালু থাকতে হবে):

```sh
su
cp /sdcard/Download/probe.sh /data/local/tmp/probe.sh
chmod +x /data/local/tmp/probe.sh
```

> `/sdcard` থেকে সরাসরি চালানো যায় না (noexec), তাই `/data/local/tmp/`-তে
> কপি করা বাধ্যতামূলক।

**চালানোর আগে নিজে যাচাই করো (Read-Only প্রমাণ):**

```sh
grep -E '> /sys|> /proc|> /dev|settings put' /data/local/tmp/probe.sh
```

কিছুই প্রিন্ট না হলে ঠিক আছে — স্ক্রিপ্ট সিস্টেমে কিছু লেখে না।

---

## ২. চারটি ফেজ — একটার পর একটা চালাও

প্রতিটি ফেজের আউটপুট আলাদা বান্ডেল ফোল্ডারে যাবে:
`/sdcard/Download/prime_game_turbo/probe-<phase>-<সময়>/`

### ফেজ ১ — `idle` (ফোন অলস অবস্থায়)

শর্ত: কোনো গেম চলবে না, চার্জার খোলা, HiOS গেম মোড OFF।

```sh
su
sh /data/local/tmp/probe.sh idle
```

সময়: ~১০–২০ সেকেন্ড। শেষে "Probe done" আর বান্ডেলের পাথ দেখাবে।

### ফেজ ২ — `game` (Free Fire Max চলাকালীন — সবচেয়ে গুরুত্বপূর্ণ)

শর্ত: Free Fire Max **ম্যাচের ভেতরে** চলতে হবে স্যাম্পলিংয়ের ৩০ সেকেন্ড।

প্রোব আগে ব্যাকগ্রাউন্ডে চালু করো, তারপর গেমে ঢোকো:

```sh
su
nohup sh /data/local/tmp/probe.sh game > /sdcard/Download/probe-game.log 2>&1 &
```

তারপর সাথে সাথে Free Fire Max খুলে একটা ম্যাচে ঢুকে খেলতে থাকো।
প্রোব নিজে ১০ সেকেন্ড অপেক্ষা করবে (তুমি গেমে ঢোকার সময় পাবে), তারপর
৩০ সেকেন্ড ধরে প্রতি ২ সেকেন্ডে মাপবে। মোট ~৫০ সেকেন্ড গেমে থাকলেই হবে।

> খেলা শেষে Termux-এ ফিরে দেখো: `cat /sdcard/Download/probe-game.log`
> — "Probe done" লেখা থাকলে বান্ডেল তৈরি।

### ফেজ ৩ — `hios_on` (HiOS গেম মোড ON অবস্থায়)

শর্ত: প্রথমে HiOS-এর **Game Mode / Game Space** চালু করে Free Fire Max-এর
জন্য গেম মোড ON করো, তারপর গেম চলাকালীন প্রোব চালাও — ফেজ ২-এর মতোই:

```sh
su
nohup sh /data/local/tmp/probe.sh hios_on > /sdcard/Download/probe-hios.log 2>&1 &
```

তারপর Free Fire Max-এ ঢুকে ম্যাচ খেলো (~৫০ সেকেন্ড)।

### ফেজ ৪ — `charging` (চার্জার লাগানো অবস্থায়)

শর্ত: চার্জার লাগানো থাকবে। গেম চালানোর দরকার নেই।

```sh
su
sh /data/local/tmp/probe.sh charging
```

---

## ৩. বান্ডেল Muse-কে পাঠানো

৪টি ফেজ শেষ হলে Termux-এ একটা কমান্ডে সব বান্ডেল একসাথে প্যাক করো:

```sh
cd /sdcard/Download/prime_game_turbo
tar -czf /sdcard/Download/prime-gaming-probe-all.tar.gz probe-*
ls -lh /sdcard/Download/prime-gaming-probe-all.tar.gz
```

তারপর `/sdcard/Download/prime-gaming-probe-all.tar.gz` ফাইলটা চ্যাটে
Muse-কে পাঠিয়ে দাও। (আলাদা আলাদা পাঠাতে চাইলে প্রতিটি `probe-<phase>-*`
ফোল্ডারও আলাদা পাঠাতে পারো।)

> বান্ডেলগুলো শুধু টেক্সট ফাইল — সাইজ খুব ছোট হবে।

---

## ৪. Self-Audit চেকলিস্ট (Phase 0)

| নিয়ম / অডিট-ফিক্স | কীভাবে মানা হয়েছে |
|---|---|
| **Read-Only (§৮)** | ✅ স্ক্রিপ্টে কোনো sysfs/proc লেখা নেই; সব লেখা শুধু `$OUT_DIR` বান্ডেলে। CI write-lint পাস (grep-এ `> /sys`, `> /proc`, `> /dev`, `settings put` — কিছুই মেলে না)। |
| **অডিট-ফিক্স #১ (বাইনারি-স্বাধীন)** | ✅ BusyBox/Toybox, `timeout`, `base64` অটো-ডিটেক্ট; না থাকলে graceful degrade। prime_gamed না থাকলেও বান্ডেল সম্পূর্ণ (probe-json ব্যবহারই করা হয়নি)। |
| **অডিট-ফিক্স #১৩ (game ফেজ)** | ✅ `nice -n 19`-এ re-exec; গেমের `/proc/<pid>`-এ শুধু stat/cgroup/cmdline; ৩০ সেকেন্ড time-series (১৫ স্যাম্পল, প্রতি ২ সে)। |
| **অডিট-ফিক্স #৮ (FPSGO)** | ✅ পাথ হার্ডকোড নয় — ৫টি candidate + `/sys/kernel`, `/sys/module`, `/proc` নাম-স্ক্যান করে runtime-এ আবিষ্কার। |
| **অডিট-ফিক্স #৭ (opacity)** | ✅ `maximum_obscuring_opacity_for_touch` dumpsys window থেকে পড়া হয় (11-display.txt)। |
| **অডিট-ফিক্স #১০ (ইউনিট)** | ✅ temp decidegree, voltage uV, current uA, freq kHz/Hz — প্রতিটি ফাইলে ইউনিট লেখা। |
| **নিয়ম ৭ (Privacy)** | ✅ getprop allowlist (serial/IMEI বাদ), settings ডাম্প থেকে android_id/password/token/account বাদ। |
| **শূন্য অনুমান (§০.২)** | ✅ প্রতিটি পাথ `[ -r ]` / `[ -d ]` দিয়ে যাচাই; না থাকলে "N/A + কারণ" — কোথাও ক্র্যাশ নয়। |
| **সম্পূর্ণ ডেলিভারেবল (§০.৩)** | ✅ probe.sh সম্পূর্ণ, কোনো TODO/placeholder নেই; VM-এ dry-run পাস (idle + game, exit 0)। |
| **ভাষা (§০.৭)** | ✅ ব্যাখ্যা বাংলায়, কোড/পাথ/কমান্ড ইংরেজিতে। |
| **Item 15 (OS Thermal IPC)** | ⚠️ Phase 0-এর কাজ নয় — শুধু sysfs থার্মাল সোর্স রেকর্ড করা হয়েছে; IPC ব্রিজ Phase 4-এ। |
| **PIX ইনস্টলার স্পেস** | ⚠️ Phase 5-এর জন্য লক করা আছে — Phase 0-এ ইমপ্লিমেন্ট করা হয়নি (নির্দেশ অনুযায়ী)। |

## ৫. Device-Verify (ফোন ছাড়া জানা যায়নি — প্রোবেই ধরা পড়বে)

- আসল FPSGO পাথ (কার্নেল-ভেদে ভিন্ন) — প্রোব রান করলেই জানা যাবে।
- `policy6`/`policy0` আছে কিনা, GPU devfreq ডিভাইসের আসল নাম।
- HiOS-এ freeform সেটিং আছে কিনা (`14-hios.txt` দেখলেই বোঝা যাবে)।
- `power_app_cfg.xml` আছে কিনা, ব্যাটারি current_now-এর সাইন/ইউনিট।
- SELinux-এ অ্যাপের আসল ডোমেইন (`02-ps-az.txt` থেকে)।
