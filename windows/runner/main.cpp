#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Nur eine Instanz je Anmeldung: ein zweiter Start holt das vorhandene
  // (evtl. im Infobereich versteckte) Fenster nach vorn und endet.
  HANDLE einzig = ::CreateMutexW(nullptr, TRUE, L"Local\\ch.rosenweg4303.messenger");
  if (einzig != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND vorhanden = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"Rosenweg Messenger (Vorschau)");
    if (vorhanden != nullptr) {
      ::ShowWindow(vorhanden, ::IsIconic(vorhanden) ? SW_RESTORE : SW_SHOW);
      ::SetForegroundWindow(vorhanden);
    }
    ::CloseHandle(einzig);
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(900, 760);
  if (!window.Create(L"Rosenweg Messenger (Vorschau)", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
