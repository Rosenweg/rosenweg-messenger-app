#include <windows.h>  // <-- This must be the first Windows header
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Data.Xml.Dom.h>

#include <cstdio>
#include <exception>
#include <string>

#include "ffi_api.h"
#include "plugin.hpp"
#include "utils.hpp"

using winrt::Windows::Data::Xml::Dom::XmlDocument;

// Rosenweg-Patch: Keine C++-Ausnahme darf ueber die FFI-Grenze nach Dart
// laufen – dort faengt sie niemand, die CRT ruft std::terminate -> abort()
// (0xC0000409, Fast-Fail 7) und die App ist weg. Upstream offen:
// MaikuB/flutter_local_notifications#2813, #2850, #2851.
// Die letzte Meldung bleibt fuer Dart abrufbar (lastError).
static std::string g_lastError;

static void merkeFehler(const char* wo) {
  std::string text = wo;
  try {
    throw;
  } catch (const winrt::hresult_error& e) {
    char code[16];
    snprintf(code, sizeof(code), "0x%08X", static_cast<uint32_t>(e.code().value));
    text += ": HRESULT ";
    text += code;
    text += " ";
    text += winrt::to_string(e.message());
  } catch (const std::exception& e) {
    text += ": ";
    text += e.what();
  } catch (...) {
    text += ": unbekannte Ausnahme";
  }
  g_lastError = text;
  OutputDebugStringA(("flutter_local_notifications_windows: " + text + "\n").c_str());
}

const char* lastError() { return g_lastError.c_str(); }

bool hasPackageIdentity() {
  if (!IsWindows8OrGreater()) return false;
  uint32_t length = 0;
  int error = GetCurrentPackageFullName(&length, nullptr);
  return error != APPMODEL_ERROR_NO_PACKAGE;
}

NativePlugin* createPlugin() { return new NativePlugin(); }

void disposePlugin(NativePlugin* plugin) { delete plugin; }

bool init(
  NativePlugin* plugin, char* appName, char* aumId, char* guid, char* iconPath,
  NativeNotificationCallback callback
) {
  try {
    string icon;
    if (iconPath != nullptr) icon = string(iconPath);
    const auto didRegister = plugin->registerApp(aumId, appName, guid, icon, callback);
    if (!didRegister) return false;
    plugin->hasIdentity = hasPackageIdentity();
    plugin->aumid = winrt::to_hstring(aumId);
    plugin->notifier = plugin->hasIdentity
      ? ToastNotificationManager::CreateToastNotifier()
      : ToastNotificationManager::CreateToastNotifier(plugin->aumid);
    plugin->history = ToastNotificationManager::History();
    plugin->isReady = true;
    return true;
  } catch (...) {
    merkeFehler("init");
    if (plugin != nullptr) plugin->isReady = false;
    return false;
  }
}

bool isValidXml(char* xml) {
  XmlDocument doc = XmlDocument();
  try {
    doc.LoadXml(winrt::to_hstring(xml));
    return true;
  } catch (winrt::hresult_error error) {
    return false;
  }
}

bool showNotification(NativePlugin* plugin, int id, char* xml, NativeStringMap bindings) {
  try {
    if (!plugin->isReady) return false;
    XmlDocument doc;
    try {
      doc.LoadXml(winrt::to_hstring(xml));
    } catch (winrt::hresult_error error) {
      return false;
    }
    ToastNotification notification(doc);
    const auto data = dataFromMap(bindings);
    notification.Tag(winrt::to_hstring(id));
    notification.Data(data);
    plugin->notifier.value().Show(notification);
    return true;
  } catch (...) {
    merkeFehler("showNotification");
    return false;
  }
}

bool scheduleNotification(NativePlugin* plugin, int id, char* xml, int time) {
  try {
    if (!plugin->isReady) return false;
    XmlDocument doc;
    try {
      doc.LoadXml(winrt::to_hstring(xml));
    } catch (winrt::hresult_error error) {
      return false;
    }
    ScheduledToastNotification notification(doc, winrt::clock::from_time_t(time));
    notification.Tag(winrt::to_hstring(id));
    plugin->notifier.value().AddToSchedule(notification);
    return true;
  } catch (...) {
    merkeFehler("scheduleNotification");
    return false;
  }
}

NativeUpdateResult updateNotification(NativePlugin* plugin, int id, NativeStringMap bindings) {
  try {
    if (!plugin->isReady) return NativeUpdateResult::failed;
    const auto tag = winrt::to_hstring(id);
    const auto data = dataFromMap(bindings);
    const auto result = plugin->notifier.value().Update(data, tag);
    return (NativeUpdateResult) result;
  } catch (...) {
    merkeFehler("updateNotification");
    return NativeUpdateResult::failed;
  }
}

void cancelAll(NativePlugin* plugin) {
  try {
    if (!plugin->isReady) return;
    if (plugin->hasIdentity) {
      plugin->history.value().Clear();
    } else {
      plugin->history.value().Clear(plugin->aumid);
    }
    for (const auto notification : plugin->notifier.value().GetScheduledToastNotifications()) {
      plugin->notifier.value().RemoveFromSchedule(notification);
    }
  } catch (...) {
    merkeFehler("cancelAll");
  }
}

void cancelNotification(NativePlugin* plugin, int id) {
  try {
    if (!plugin->isReady) return;
    const auto tag = winrt::to_hstring(id);
    if (plugin->hasIdentity) plugin->history.value().Remove(tag);
    for (const auto notification : plugin->notifier.value().GetScheduledToastNotifications()) {
      if (notification.Tag() == tag) {
        plugin->notifier.value().RemoveFromSchedule(notification);
        return;
      }
    }
  } catch (...) {
    merkeFehler("cancelNotification");
  }
}

NativeNotificationDetails* getActiveNotifications(NativePlugin* plugin, int* size) {
  try {
    // TODO: Get more details here
    if (!plugin->isReady || !plugin->hasIdentity) {
      *size = 0;
      return nullptr;
    }
    const auto active = plugin->history.value().GetHistory();
    *size = active.Size();
    const auto result = new NativeNotificationDetails[*size];
    int index = 0;
    for (const auto notification : active) {
      const auto tag = notification.Tag();
      const auto tagStr = winrt::to_string(tag);
      const auto tagInt = std::stoi(tagStr);
      result[index++].id = tagInt;
    }
    return result;
  } catch (...) {
    merkeFehler("getActiveNotifications");
    *size = 0;
    return nullptr;
  }
}

NativeNotificationDetails* getPendingNotifications(NativePlugin* plugin, int* size) {
  try {
    // TODO: Get more details here
    if (!plugin->isReady) {
      *size = 0;
      return nullptr;
    }
    const auto pending = plugin->notifier.value().GetScheduledToastNotifications();
    *size = pending.Size();
    const auto result = new NativeNotificationDetails[*size];
    int index = 0;
    for (const auto notification : pending) {
      const auto tag = notification.Tag();
      const auto tagStr = winrt::to_string(tag);
      const auto tagInt = std::stoi(tagStr);
      result[index++].id = tagInt;
    }
    return result;
  } catch (...) {
    merkeFehler("getPendingNotifications");
    *size = 0;
    return nullptr;
  }
}

void freeDetailsArray(NativeNotificationDetails* ptr) { delete[] ptr; }

void freeLaunchDetails(NativeLaunchDetails details) {
  if (details.payload != nullptr) delete[] details.payload;
  for (int index = 0; index < details.data.size; index++) {
    const auto pair = details.data.entries[index];
    delete pair.key;
    delete pair.value;
  }
  if (details.data.entries != nullptr) delete[] details.data.entries;
}
