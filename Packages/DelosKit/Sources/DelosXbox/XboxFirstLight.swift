#if DELOS_XBOX
/// The first light on a console (XboxFirstLight.kt): starts a session, connects, counts the incoming video for the settings' seconds and ends the
/// session, whatever happens on the way. Blocking; the thread's ``XboxStop`` stops it (the session is still ended).
struct XboxFirstLight {
    let http: any XboxHttp
    let tokens: XboxTokens
    let store: any XboxStore
    let transports: XboxTransportFactory
    let clock: any XboxClock
    let log: XboxLog

    func run(_ console: XboxConsole, _ name: String, _ settings: XboxStreamSettings, locale: String, timezoneOffsetMinutes: Int,
             _ progress: XboxRun.Listener = XboxRun.Listener()) -> XboxReport {
        let report = XboxReport(name, settings)
        log.line("run: test \(name), identity \(settings.identity.os), offer \(settings.offer.rawValue)")
        let api = XboxApi(http, tokens, settings.identity, log)
        let session = XboxSession(api, tokens, store, clock, log)
        do {
            progress.stage(.starting)
            defer { report.states = session.states }
            // The region that knows the console is the one that starts it
            _ = try api.consoles()
            try session.start(.console(console.id), locale: locale, timezoneOffsetMinutes: timezoneOffsetMinutes)
            try XboxRun(session: session, settings: settings, transports: transports, media: nil, store: store, clock: clock, log: log, report: report,
                        listener: progress).run()
        } catch {
            report.failure = error
        }
        progress.stage(.ending)
        session.close()
        report.lines().forEach { log.line("result: \($0)") }
        return report
    }
}
#endif
