#include "icons.h"
#include "mailbackend.h"
#include <QCommandLineParser>
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlComponent>
#include <QQmlContext>
#include <QStandardPaths>
#include <QTimer>
#include <cstdio>

#ifdef MAIL_TEST_DRIVER
int drive(QGuiApplication &app, QQmlApplicationEngine &engine, MailBackend &backend); // tests/driver.cpp
#endif

static const char *const NAME = "youvegotmail.asoc";

// Ubuntu Touch says how large things should be in GRID_UNIT_PX, where 8 is a desktop's scale. An app that is
// not made of Lomiri's own components has to take that up itself, before Qt starts, or it is drawn tiny.
static qreal scaleForScreen() {
    if (qEnvironmentVariableIsSet("QT_SCALE_FACTOR")) return qMax(1.0, qEnvironmentVariable("QT_SCALE_FACTOR").toDouble());
    const qreal scale = qEnvironmentVariableIntValue("GRID_UNIT_PX") / 8.0;
    if (scale <= 1) return 1;
    qputenv("QT_SCALE_FACTOR", QByteArray::number(scale));
    return scale;
}

int main(int argc, char *argv[]) {
    const qreal scale = scaleForScreen();
    // The web view shares the window's graphics and must be told before the application exists.
    QCoreApplication::setAttribute(Qt::AA_ShareOpenGLContexts);
    QCoreApplication::setAttribute(Qt::AA_UseHighDpiPixmaps);
    QGuiApplication app(argc, argv);
    // A confined app may write only in the folders named after its click package.
    app.setApplicationName(NAME);
    app.setOrganizationName(NAME);
    app.setApplicationDisplayName("You've got Mail");
    app.setApplicationVersion(APP_VERSION);

    QCommandLineParser parser;
    QCommandLineOption selftest("selftest", "Check that the pieces fit together, and leave.");
    parser.addOption(selftest);
    parser.parse(app.arguments());

    const auto in = [](QStandardPaths::StandardLocation where) { return QStandardPaths::writableLocation(where) + "/" + NAME; };
    QQmlApplicationEngine engine;
    QQmlComponent web(&engine);
    web.setData("import QtWebEngine 1.5; WebEngineProfile { }", QUrl());
    MailBackend backend(in(QStandardPaths::GenericDataLocation), in(QStandardPaths::GenericCacheLocation) + "/files", web.isReady());
    backend.setProperty("engine", QVariant::fromValue<QQmlEngine *>(&engine));
    engine.addImageProvider("icon", new Icons);
    engine.rootContext()->setContextProperty("mailBackend", &backend);
    engine.rootContext()->setContextProperty("uiScale", scale);
    engine.load(QUrl("qrc:/qml/Main.qml"));
    if (engine.rootObjects().isEmpty()) return 1;

    if (parser.isSet(selftest)) {
        int failures = 0;
        const auto check = [&](const char *what, bool ok) { std::printf("%s %s\n", ok ? "PASS" : "FAIL", what); failures += !ok; };
        check("core answers", backend.call("state", {}).value("ok").toBool());
        check("provider table", backend.call("providers", {}).value("providers").toList().size() == 28);
        check("privacy policy is in the app", backend.policy().contains("A System of Cells"));
        std::printf("web view available: %s\n", web.isReady() ? "yes" : "no");
        QTimer::singleShot(300, &app, [&]() { app.exit(failures ? 1 : 0); });
        return app.exec();
    }
#ifdef MAIL_TEST_DRIVER
    if (qEnvironmentVariableIsSet("MAIL_TEST_DRIVER")) return drive(app, engine, backend);
#endif
    return app.exec();
}
