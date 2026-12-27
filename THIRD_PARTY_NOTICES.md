# Third-party components and data

The [MIT license](LICENSE) covers original Trading Agent Desktop code and accompanying documentation. It does not change any rights in third-party software, public certificates, names, market data, news, user content or model output. There is no separate commercial edition of this code in this repository.

## Windows application

- [Microsoft.Web.WebView2 1.0.4402.50](https://www.nuget.org/packages/Microsoft.Web.WebView2/1.0.4402.50) supplies the .NET Framework WinForms and Core bindings and the x64 loader. The package contains a three-clause BSD license and third-party notices, including notices for ANTLR and StringTemplate. Every build copies Microsoft's `LICENSE.txt` and `NOTICE.txt` unmodified next to the application. `LICENSE-TradingAgent.txt` contains this project's separate MIT license in new builds. Microsoft DLLs must never be submitted for signing as project binaries.
- The Microsoft Edge WebView2 Runtime and .NET Framework 4.8 are Windows prerequisites. The runtime, browser, Windows SDK and .NET SDK are not bundled in the app. [WebView2 distribution options](https://learn.microsoft.com/en-us/microsoft-edge/webview2/concepts/distribution).
- Only the standalone Windows setup uses [NSIS](https://nsis.sourceforge.io/License). Its installer code and standard plug-ins are subject to their respective upstream licenses. Historical v0.4.5 uses the LZMA module. The new standalone build uses zlib. Store MSIX packages contain neither NSIS nor its uninstaller.

## macOS application

The Swift app links to system libraries and frameworks including the system libcurl through the SDK headers. It invokes macOS tools for some operations, including ZIP export. It does not ship copies of these tools, the SDK or AI models.

## Data and network services

Both clients include a public CA certificate (`TradingAgent/MoexRoot.crt`, SHA-256 of the file `936a43fea6e8e525bcc0f81acd9c3d21b4fc4b9b68acea7906d698005afc6504`). It is used in specific HTTPS requests, never installed in the system trust store. Security identifiers are factual references. The project does not grant redistribution rights to quotes, articles or provider services. Check the data supplier's terms, including [MOEX ISS](https://docshub.moex.com/docs/protocols/ISS/developer_guide/requests_send) and [TradeAlmanac](https://tradealmanac.com/ru/api-terms), before reusing any data. See the [privacy policy](PRIVACY.md) for the list of services.
