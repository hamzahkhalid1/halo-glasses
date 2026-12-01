// halo_ancs.h: shows iPhone notifications on the glasses.
//
// Uses Apple's Notification Center Service (ANCS), which every iPhone offers to paired
// Bluetooth accessories. The glasses read the notification's app, title and message and
// show them on the display. Nothing is stored.
//
// The first time, the iPhone asks to pair with HALO, then asks
// "Allow HALO to receive your notifications?". Tap Pair and Allow.
// You can turn it off any time: iPhone Settings > Bluetooth > (i) next to HALO > Share System Notifications.
//
// Built straight on the NimBLE host API that the esp32 core's BLE library runs on.

#pragma once
#include <Arduino.h>

#if !__has_include(<host/ble_hs.h>)
// This board's Bluetooth runs on a different stack (e.g. the ESP32-CAM), so iPhone
// notifications are off. Everything else works. The XIAO ESP32S3 Sense supports them.
namespace ancs {
volatile bool pending = false, linked = false;
char app[24] = "", title[40] = "", message[100] = "";
uint8_t category = 0;
void setup() {}
void begin(uint16_t) {}
}
#else

#include <host/ble_hs.h>
#include <host/ble_gap.h>
#include <host/ble_gatt.h>
#include <host/ble_uuid.h>

namespace ancs {

// ---- results for the sketch (read in loop) ----
volatile bool pending = false;     // a new notification is ready
volatile bool linked = false;      // subscribed to the iPhone's notifications
char app[24], title[40], message[100];
uint8_t category = 0;              // 1 = incoming call, 2 = missed call, 4 = social, 6 = email ...

static uint16_t conn = 0xFFFF;
static uint16_t svcStart, svcEnd, nsHandle, cpHandle, dsHandle, nsCccd, dsCccd;
static ble_uuid_any_t SVC, NS, CP, DS;
static struct ble_gap_event_listener listener;
static uint8_t buf[400];
static size_t bufLen = 0;
static uint8_t lastCategory = 0;

// short names for common apps
static void appName(const char *id, char *out, size_t n) {
  static const char *map[][2] = {
    {"com.apple.MobileSMS", "Messages"}, {"com.apple.mobilephone", "Phone"}, {"com.apple.mobilemail", "Mail"},
    {"com.apple.mobilecal", "Calendar"}, {"com.apple.reminders", "Reminders"}, {"net.whatsapp.WhatsApp", "WhatsApp"},
    {"com.burbn.instagram", "Instagram"}, {"com.toyopagroup.picaboo", "Snapchat"}, {"ph.telegra.Telegraph", "Telegram"},
    {"com.hammerandchisel.discord", "Discord"}, {"com.tinyspeck.chatlyio", "Slack"}, {"com.google.Gmail", "Gmail"},
    {"com.atebits.Tweetie2", "X"}, {"com.facebook.Messenger", "Messenger"}, {"com.microsoft.skype.teams", "Teams"}
  };
  for (auto &m : map) if (!strcmp(id, m[0])) { strlcpy(out, m[1], n); return; }
  const char *dot = strrchr(id, '.');            // otherwise the last part of the app id
  strlcpy(out, dot ? dot + 1 : id, n);
}

static void reset() {
  conn = 0xFFFF; linked = false; bufLen = 0;
  svcStart = svcEnd = nsHandle = cpHandle = dsHandle = nsCccd = dsCccd = 0;
}

// ---- subscribe: Data Source first, then Notification Source ----
static int onSubscribed(uint16_t c, const struct ble_gatt_error *err, struct ble_gatt_attr *attr, void *arg) {
  if (err->status != 0) { Serial.printf("ANCS: subscribe failed (%d)\n", err->status); return 0; }
  if ((uintptr_t)arg == 1) {
    static const uint8_t on[2] = {1, 0};
    ble_gattc_write_flat(c, nsCccd, on, 2, onSubscribed, (void *)2);
  } else {
    linked = true;
    Serial.println("ANCS: receiving iPhone notifications");
  }
  return 0;
}

static int onDsc(uint16_t c, const struct ble_gatt_error *err, uint16_t chrVal, const struct ble_gatt_dsc *dsc, void *arg) {
  if (err->status == 0 && dsc && ble_uuid_u16(&dsc->uuid.u) == 0x2902) {
    if (chrVal == nsHandle) nsCccd = dsc->handle;
    if (chrVal == dsHandle) dsCccd = dsc->handle;
  } else if (err->status == BLE_HS_EDONE) {
    if (!nsCccd || !dsCccd) { Serial.println("ANCS: notification switches not found"); return 0; }
    static const uint8_t on[2] = {1, 0};
    ble_gattc_write_flat(c, dsCccd, on, 2, onSubscribed, (void *)1);
  }
  return 0;
}

static int onChr(uint16_t c, const struct ble_gatt_error *err, const struct ble_gatt_chr *chr, void *arg) {
  if (err->status == 0 && chr) {
    if (!ble_uuid_cmp(&chr->uuid.u, &NS.u)) nsHandle = chr->val_handle;
    if (!ble_uuid_cmp(&chr->uuid.u, &CP.u)) cpHandle = chr->val_handle;
    if (!ble_uuid_cmp(&chr->uuid.u, &DS.u)) dsHandle = chr->val_handle;
  } else if (err->status == BLE_HS_EDONE) {
    if (!nsHandle || !cpHandle || !dsHandle) { Serial.println("ANCS: characteristics missing"); return 0; }
    ble_gattc_disc_all_dscs(c, svcStart, svcEnd, onDsc, nullptr);
  }
  return 0;
}

static int onSvc(uint16_t c, const struct ble_gatt_error *err, const struct ble_gatt_svc *svc, void *arg) {
  if (err->status == 0 && svc) { svcStart = svc->start_handle; svcEnd = svc->end_handle; }
  else if (err->status == BLE_HS_EDONE) {
    if (!svcStart) { Serial.println("ANCS: this phone doesn't offer notifications"); return 0; }
    ble_gattc_disc_all_chrs(c, svcStart, svcEnd, onChr, nullptr);
  }
  return 0;
}

static void discover() {
  if (conn == 0xFFFF || svcStart) return;
  ble_gattc_disc_svc_by_uuid(conn, &SVC.u, onSvc, nullptr);
}

// ---- a notification arrived: ask for its app, title and message ----
static void requestDetails(const uint8_t *uid) {
  uint8_t cmd[] = { 0, uid[0], uid[1], uid[2], uid[3],
                    0,                                   // app id
                    1, sizeof(title) - 1, 0,             // title, max length
                    3, sizeof(message) - 1, 0 };         // message, max length
  bufLen = 0;
  ble_gattc_write_flat(conn, cpHandle, cmd, sizeof(cmd), nullptr, nullptr);
}

// details can arrive split over several packets: collect until all 3 parts are in
static void collect(const uint8_t *d, size_t n) {
  if (bufLen + n > sizeof(buf)) bufLen = 0;
  memcpy(buf + bufLen, d, n); bufLen += n;
  if (bufLen < 5 || buf[0] != 0) { bufLen = 0; return; }
  size_t i = 5; int got = 0;
  char a[64] = "", t[sizeof(title)] = "", m[sizeof(message)] = "";
  while (i + 3 <= bufLen) {
    uint8_t id = buf[i]; uint16_t len = buf[i + 1] | (buf[i + 2] << 8);
    if (i + 3 + len > bufLen) return;                    // wait for the rest
    char *dst = id == 0 ? a : id == 1 ? t : m;
    size_t cap = id == 0 ? sizeof(a) : id == 1 ? sizeof(t) : sizeof(m);
    size_t k = min((size_t)len, cap - 1); memcpy(dst, buf + i + 3, k); dst[k] = 0;
    i += 3 + len; got++;
  }
  if (got < 3) return;
  appName(a, app, sizeof(app));
  strlcpy(title, t, sizeof(title)); strlcpy(message, m, sizeof(message));
  category = lastCategory;
  bufLen = 0;
  pending = true;
}

static int onGap(struct ble_gap_event *e, void *arg) {
  switch (e->type) {
    case BLE_GAP_EVENT_ENC_CHANGE:
      if (e->enc_change.conn_handle == conn && e->enc_change.status == 0) discover();
      break;
    case BLE_GAP_EVENT_NOTIFY_RX: {
      if (e->notify_rx.conn_handle != conn || !linked) break;
      uint8_t d[256]; uint16_t n = 0;
      if (ble_hs_mbuf_to_flat(e->notify_rx.om, d, sizeof(d), &n) != 0 && n == 0) break;
      uint16_t h = e->notify_rx.attr_handle;
      if (h == nsHandle && n >= 8) {
        bool added = d[0] == 0, preExisting = d[1] & 0x04, silent = d[1] & 0x01;
        if (added && !preExisting && !silent) { lastCategory = d[2]; requestDetails(d + 4); }
      } else if (h == dsHandle) {
        collect(d, n);
      }
      break;
    }
    case BLE_GAP_EVENT_DISCONNECT:
      if (e->disconnect.conn.conn_handle == conn) reset();
      break;
  }
  return 0;
}

// call once after BLE.begin()
void setup() {
  ble_uuid_from_str(&SVC, "7905f431-b5ce-4e99-a40f-4b1e122d00d0");
  ble_uuid_from_str(&NS,  "9fbf120d-6301-42d9-8c58-25e699a21dbd");
  ble_uuid_from_str(&CP,  "69d1d8f3-45e1-49a8-9821-9bbdfdaad9d9");
  ble_uuid_from_str(&DS,  "22eac6e9-24d6-4bb5-be44-b36ace7c7bfb");
  reset();
  ble_gap_event_listener_register(&listener, onGap, nullptr);
}

// call a moment after the iPhone connects: pairs (once) and then subscribes
void begin(uint16_t connHandle) {
  reset();
  conn = connHandle;
  struct ble_gap_conn_desc desc;
  if (ble_gap_conn_find(conn, &desc) == 0 && desc.sec_state.encrypted) { discover(); return; }   // paired before
  int rc = ble_gap_security_initiate(conn);
  if (rc == BLE_HS_EALREADY) discover();                // link already encrypted
  else if (rc != 0) Serial.printf("ANCS: pairing request failed (%d)\n", rc);
}

}  // namespace ancs

#endif  // NimBLE available
