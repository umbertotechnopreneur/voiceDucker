/* VBWR B
 * Project: VoiceDucker
 * Repository: https://github.com/umbertotechnopreneur/VoiceDucker
 * Creator: Umberto Giacobbi | https://umbertogiacobbi.biz
 * VibeWare initiative: Human intent, AI execution, and plenty of tokens
 * Manifesto: https://umbertogiacobbi.biz/vibeware/manifesto
 * Created with AI: OpenAI Codex assisted the initial implementation; Git history
 * Human guidance: Umberto Giacobbi defined the purpose and audio behavior
 * Evidence: Git history
 * Copyright (c) 2026 Umberto Giacobbi
 * License: MIT
 * VBWR E */

using Microsoft.UI.Xaml;
using System.Reflection;
using System.Runtime.InteropServices;

namespace VoiceDucker;

/// <summary>
/// Owns the application lifetime and enforces a single desktop instance.
/// </summary>
public partial class App : Application
{
    #region Private fields

    private SingleInstanceService? _singleInstance;
    private MainWindow? _window;
    private MemoryGuard? _memoryGuard;
    private static Serilog.Core.Logger? _diagnostics;
    internal const string DiagnosticsId = "VoiceDucker";
    internal static Serilog.ILogger Diagnostics => _diagnostics ?? Serilog.Log.Logger;

    #endregion

    #region Initialization

    /// <summary>
    /// Initializes the XAML application.
    /// </summary>
    public App()
    {
        InitializeComponent();
    }

    #endregion

    #region Implementation

    /// <summary>
    /// Starts the main window, or restores the existing tray window after a second launch.
    /// </summary>
    /// <param name="args">Details about the launch request and process.</param>
    protected override void OnLaunched(Microsoft.UI.Xaml.LaunchActivatedEventArgs args)
    {
        _singleInstance = new SingleInstanceService();
        if (!_singleInstance.IsPrimary)
        {
            // Transfer foreground permission when the existing window is ready.
            // The named event, rather than the window title, delivers activation.
            var existingWindow = FindWindow(null, "VoiceDucker");
            if (existingWindow == IntPtr.Zero)
            {
                existingWindow = FindWindow(null, "VoiceDucker - Trial Expired");
            }

            for (var days = 1; existingWindow == IntPtr.Zero && days <= 30; days++)
            {
                existingWindow = FindWindow(null, $"VoiceDucker - Free Trial, {days} {(days == 1 ? "day" : "days")} remaining");
            }

            if (existingWindow == IntPtr.Zero)
            {
                // Trial editions change the window title; still reactivate the existing instance.
                using var existingProcess = System.Diagnostics.Process.GetProcessesByName("VoiceDucker")
                    .FirstOrDefault(process => process.Id != Environment.ProcessId && process.MainWindowHandle != IntPtr.Zero);
                existingWindow = existingProcess?.MainWindowHandle ?? IntPtr.Zero;
            }

            if (existingWindow != IntPtr.Zero)
            {
                GetWindowThreadProcessId(existingWindow, out var processId);
                _ = AllowSetForegroundWindow(processId);
            }

            _singleInstance.RequestActivation();
            _singleInstance.Dispose();
            _singleInstance = null;
            Exit();
            return;
        }

        var reporting = new Tools.Widgets.WidgetErrorReporting("voiceducker");
        _diagnostics = Tools.Widgets.VibeWareDiagnostics.CreateLogger(DiagnosticsId);
        Diagnostics.Information("VoiceDucker started. Version {Version}", ReadDisplayVersion());
        UnhandledException += (_, error) =>
        {
            if (!error.Handled)
                reporting.CaptureFatal("ui.unhandled", error.Exception);
            Diagnostics.Error("Unhandled application error {ErrorType} ({HResult})",
                error.Exception.GetType().Name, error.Exception.HResult);
        };
        _window = new MainWindow();
        _window.Closed += (_, _) =>
        {
            reporting.Dispose();
            _memoryGuard?.Dispose();
            _memoryGuard = null;
            _window = null;
            try
            {
                _singleInstance?.Dispose();
            }
            finally
            {
                _singleInstance = null;
                Diagnostics.Information("VoiceDucker closed.");
                _diagnostics?.Dispose();
                _diagnostics = null;
                Exit();
            }
        };

        var dispatcher = _window.DispatcherQueue;
        _singleInstance.Listen(() =>
            dispatcher.TryEnqueue(() => _window?.ShowForRepeatedLaunch()));
        var primaryWindow = _window;
        _memoryGuard = new MemoryGuard(primaryWindow.StopAudioForMemoryRecovery);
        // MainWindow's earlier handler decides between tray mode and an actual exit.
        // Cancel the guard before the close handlers begin potentially slow audio cleanup.
        _window.AppWindow.Closing += (_, closing) =>
        {
            if (!closing.Cancel) _memoryGuard?.Dispose();
        };
        _window.Activate();
    }

    /// <summary>Uses the app's build metadata for both portable and packaged editions.</summary>
    internal static string ReadDisplayVersion()
    {
        var assembly = typeof(App).Assembly;
        var version = assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion;
        return version?.Split('+')[0] ?? assembly.GetName().Version?.ToString(3) ?? "unknown";
    }

    /// <summary>Reads the separate MSIX version only for a process with package identity.</summary>
    internal static string? ReadPackageVersion()
    {
        const int insufficientBuffer = 122;
        uint length = 0;
        if (GetCurrentPackageFullName(ref length, IntPtr.Zero) != insufficientBuffer) return null;
        try
        {
            var version = Windows.ApplicationModel.Package.Current.Id.Version;
            return $"{version.Major}.{version.Minor}.{version.Build}.{version.Revision}";
        }
        catch (Exception error) when (error is InvalidOperationException or COMException)
        {
            return null;
        }
    }

    /// <summary>Probes the package-name buffer size without reading the package name.</summary>
    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern int GetCurrentPackageFullName(ref uint length, IntPtr buffer);

    /// <summary>
    /// Finds a top-level window by class and title for the existing-instance lookup.
    /// </summary>
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr FindWindow(string? className, string windowName);

    /// <summary>
    /// Retrieves the process that owns a native window handle.
    /// </summary>
    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);

    /// <summary>
    /// Lets the existing application process bring its window to the foreground.
    /// </summary>
    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool AllowSetForegroundWindow(uint processId);

    #endregion
}
