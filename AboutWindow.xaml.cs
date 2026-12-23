/* VBWR B
 * Project: VoiceDucker
 * Repository: https://github.com/umbertotechnopreneur/VoiceDucker
 * Creator: Umberto Giacobbi | https://umbertogiacobbi.biz
 * VibeWare: Human intent, AI execution, and plenty of tokens
 * Manifesto: https://umbertogiacobbi.biz/vibeware/manifesto
 * Created with AI: See file history for implementation provenance.
 * Modified with AI: OpenAI Codex; source attribution and release preparation, 2026-10-09.
 * Human guidance: Umberto Giacobbi requested branding and the public 0.1.0 release.
 * Evidence: Git history and GitHub Actions; this header does not certify human review.
 * Copyright (c) 2026 Umberto Giacobbi
 * SPDX-License-Identifier: MIT
 * License: MIT - see LICENSE
 * VBWR E */

using Microsoft.UI.Xaml;
using Tools.Widgets;
using Windows.ApplicationModel.DataTransfer;

namespace VoiceDucker;

/// <summary>
/// Presents application version information and the permanent publication links.
/// </summary>
public sealed partial class AboutWindow : Window
{
    private bool _closed;
    private readonly string _version;
    private VibeWareDiagnostics.SupportPreview? _preview;
    private string? _archive;

    #region Initialization

    /// <summary>
    /// Initializes the About content using the supplied application version.
    /// </summary>
    internal AboutWindow(string version)
    {
        InitializeComponent();
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "AppIcon.ico"));
        _version = version;
        var package = App.ReadPackageVersion();
        VersionText.Text = package is not null && package != _version
            ? $"App {_version}\nPackage {package}"
            : $"Version {_version}";
        CopyVersionButton.IsEnabled = _version != "unknown";

        Closed += (_, _) => { _closed = true; _preview = null; };
        AboutPanel.Loaded += OnAboutPanelLoaded;
    }

    #endregion

    #region Implementation

    /// <summary>
    /// Sizes the window after its content can be measured at the current display scale.
    /// </summary>
    private void OnAboutPanelLoaded(object sender, RoutedEventArgs args)
    {
        AboutPanel.Loaded -= OnAboutPanelLoaded;
        WindowContentSizing.Fit(this, AboutPanel, 780);
    }

    /// <summary>
    /// Closes the About window without affecting the main application.
    /// </summary>
    private void Close_Click(object sender, RoutedEventArgs args) => Close();

    /// <summary>Copies only the displayed build number and retains a selectable fallback.</summary>
    private void CopyVersion_Click(object sender, RoutedEventArgs args)
    {
        CopyStatus.Visibility = Visibility.Visible;
        try
        {
            var package = new DataPackage();
            package.SetText(_version);
            Clipboard.SetContent(package);
            Clipboard.Flush();
            CopyStatus.Text = "Version copied.";
        }
        catch (Exception error)
        {
            App.Diagnostics.Warning("Version copy failed. Error {ErrorType}", error.GetType().Name);
            CopyStatus.Text = $"Copy manually  {_version}";
        }
    }

    /// <summary>Previews locally and requires separate requests to save or compose.</summary>
    private async void PrepareDiagnostics(object sender, RoutedEventArgs args)
    {
        if (_closed || !PreviewButton.IsEnabled) return;
        PreviewButton.IsEnabled = CreateZipButton.IsEnabled = EmailDiagnosticsButton.IsEnabled = false;
        DiagnosticsStatus.Visibility = Visibility.Visible;
        DiagnosticsStatus.Text = "Preparing diagnostics…";
        try
        {
            if (ReferenceEquals(sender, PreviewButton))
            {
                _archive = null;
                _preview = null;
                PreviewText.Visibility = Visibility.Collapsed;
                var preview = await Task.Run(() => VibeWareDiagnostics.PrepareSupportArchive(App.DiagnosticsId));
                if (_closed) return;
                _preview = preview;
                PreviewText.Text = preview.Sample;
                PreviewText.Visibility = Visibility.Visible;
                DiagnosticsStatus.Text = $"Preview ready. No ZIP has been saved.\nSave to {preview.Path}";
                return;
            }
            if (ReferenceEquals(sender, CreateZipButton) && _preview is { } reviewed)
            {
                var saved = await Task.Run(() => VibeWareDiagnostics.SaveSupportArchive(reviewed));
                if (_closed) return;
                _archive = saved;
                _preview = null;
                VibeWareDiagnostics.RevealArchive(saved);
                DiagnosticsStatus.Text = $"ZIP saved to {saved}";
                return;
            }
            if (!ReferenceEquals(sender, EmailDiagnosticsButton) || _archive is not { } archive || !File.Exists(archive))
            {
                _archive = null;
                DiagnosticsStatus.Text = "Preview the logs and save a ZIP before opening a draft.";
                return;
            }

            var result = await Task.Run(() => VibeWareDiagnostics.OpenEmailDraft("VoiceDucker", archive));
            if (_closed) return;
            DiagnosticsStatus.Text = result switch
            {
                SupportEmailResult.Completed => $"Diagnostics ZIP saved to {archive}",
                SupportEmailResult.ManualAttachment => $"Attach the ZIP from {archive} to the draft.",
                _ => $"No compatible email app was found. Diagnostics ZIP saved to {archive}"
            };
        }
        catch (Exception error)
        {
            App.Diagnostics.Warning("Diagnostics preparation failed. Error {ErrorType}", error.GetType().Name);
            if (_closed) return;
            DiagnosticsStatus.Text = _archive is null
                ? "Could not prepare diagnostics. Make sure recent logs are available."
                : $"Could not open {(ReferenceEquals(sender, EmailDiagnosticsButton) ? "email" : "File Explorer")}. ZIP saved to {_archive}";
        }
        finally
        {
            if (!_closed)
            {
                PreviewButton.IsEnabled = true;
                CreateZipButton.IsEnabled = _preview is not null;
                EmailDiagnosticsButton.IsEnabled = _archive is not null;
            }
        }
    }

    #endregion
}
