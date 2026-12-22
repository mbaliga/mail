// Drives the real app against a real mail server, the way a person would: by what is on the screen. Built only
// with -DMAIL_TEST_DRIVER=ON (CI), never into the click. MAIL_TEST_DRIVER names a folder for the pictures.
#include "../cpp/mailbackend.h"
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQuickItem>
#include <QQuickWindow>
#include <QtTest>
#include <cstdio>

namespace {
QQuickWindow *window;
QString folder;
int failures = 0;

QQuickItem *find(QQuickItem *in, const QString &name) {
    if (!in || !in->isVisible() || in->opacity() < 0.05) return nullptr;
    // The page on top was added last.
    const auto kids = in->childItems();
    for (int i = kids.size() - 1; i >= 0; --i)
        if (QQuickItem *r = find(kids[i], name)) return r;
    return in->objectName() == name ? in : nullptr;
}
QQuickItem *seeText(QQuickItem *in, const QString &text) {
    if (!in || !in->isVisible() || in->opacity() < 0.05) return nullptr;
    const auto kids = in->childItems();
    for (int i = kids.size() - 1; i >= 0; --i)
        if (QQuickItem *r = seeText(kids[i], text)) return r;
    return in->property("text").toString().contains(text) ? in : nullptr;
}
bool check(const QString &what, bool ok) {
    std::printf("%s %s\n", ok ? "PASS" : "FAIL", qPrintable(what));
    std::fflush(stdout);
    failures += !ok;
    return ok;
}
bool see(const QString &text, int ms = 15000) {
    return check("see \"" + text + "\"", QTest::qWaitFor([&]() { return seeText(window->contentItem(), text) != nullptr; }, ms));
}
bool gone(const QString &text, int ms = 15000) {
    return check("no longer \"" + text + "\"", QTest::qWaitFor([&]() { return seeText(window->contentItem(), text) == nullptr; }, ms));
}
void shot(const QString &name) {
    QTest::qWait(500);
    window->grabWindow().save(folder + "/" + name + ".png");
}
void press(QQuickItem *i) {
    QTest::qWait(250); // a page still sliding in would be pressed where it isn't
    const QPointF at = i->mapToScene(QPointF(i->width() / 2, i->height() / 2));
    QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, at.toPoint());
    QTest::qWait(250);
}
void tap(const QString &name) {
    QQuickItem *i = nullptr;
    QTest::qWaitFor([&]() { i = find(window->contentItem(), name); return i && i->isEnabled(); }, 10000);
    if (check("tap " + name, i && i->isEnabled())) press(i);
}
void tapText(const QString &text) {
    QQuickItem *i = nullptr;
    QTest::qWaitFor([&]() { i = seeText(window->contentItem(), text); return i != nullptr; }, 10000);
    if (check("tap \"" + text + "\"", i != nullptr)) press(i);
}
void type(const QString &name, const QString &text) {
    tap(name);
    QQuickItem *i = find(window->contentItem(), name);
    if (i) i->setProperty("text", text);
    QTest::qWait(100);
}
} // namespace

int drive(QGuiApplication &, QQmlApplicationEngine &engine, MailBackend &backend) {
    folder = qEnvironmentVariable("MAIL_TEST_DRIVER");
    window = qobject_cast<QQuickWindow *>(engine.rootObjects().first());
    QTest::qWaitForWindowExposed(window);

    if (qEnvironmentVariable("MAIL_TEST_PART") == "2") {
        // A second start with the server gone: the mail is there, and what is wrong is said.
        see("Hello from the test server");
        see("Could not reach");
        shot("9-offline");
        tapText("Hello from the test server");
        see("Hello from the test server");
        tap("back");
        tap("settings");
        tapText("ada@example.test");
        shot("10-settings");
        tap("remove");
        see("not");
        see("get");
        check("nothing is kept", backend.call("state", {}).value("accounts").toList().isEmpty());
        return failures ? 1 : 0;
    }

    see("set up yet");
    shot("1-first-run");
    tap("addAccount");
    type("email", "someone@outlook.com");
    tap("primary");
    see("Microsoft lets mail apps in only through its own sign-in page");
    check("no password box for a provider that cannot work", !find(window->contentItem(), "password"));
    shot("2-outlook");
    tap("primary");
    type("email", "ada@icloud.com");
    shot("3-address");
    tap("primary");
    see("app-specific password");
    see("no keychain");
    shot("4-icloud");
    tap("back");
    type("email", "ada@example.test");
    type("name", "Ada");
    tap("primary");
    see("Couldn\u2019t find mail servers for example.test");
    type("imapHost", "localhost");
    type("imapPort", "10993");
    type("smtpHost", "localhost");
    type("smtpPort", "10465");
    type("password", "wrong");
    tap("primary");
    see("The server didn't accept that sign-in", 30000);
    shot("5-refused");
    type("password", "correct horse");
    tap("primary");
    see("new mail", 30000);
    see("Hello from the test server");
    see("Checked just now");
    shot("6-inbox");

    tapText("Hello from the test server");
    see("1 picture is waiting. Load");
    QTest::qWait(2500);
    shot("7-message");
    tap("reply");
    see("Reply");
    if (QQuickItem *body = find(window->contentItem(), "text")) body->setProperty("text", "Thank you!\n" + body->property("text").toString());
    shot("8-reply");
    tap("primary");
    see("Sending");
    check("undo is offered", find(window->contentItem(), "undo") != nullptr);
    tap("undo");
    see("Thank you!");
    tap("primary");
    see("Sending");
    tap("back");
    // Ten seconds to change one's mind, then it goes; the test server puts it into this same mailbox.
    QTest::qWait(12000);
    tap("status");
    see("Re: Hello from the test server", 20000);
    shot("8b-inbox");

    tapText("Re: Hello from the test server");
    tap("archive");
    see("Archived");
    gone("Re: Hello from the test server");
    tap("undo");
    see("Re: Hello from the test server");
    tap("search");
    type("words", "thank");
    see("Re: Hello from the test server");
    shot("8c-search");
    tap("back");
    tap("folders");
    see("Archive");
    shot("8d-folders");
    tap("back");
    return failures ? 1 : 0;
}
