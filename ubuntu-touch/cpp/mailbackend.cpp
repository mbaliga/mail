#include "mailbackend.h"
#include <QClipboard>
#include <QDir>
#include <QFile>
#include <QGuiApplication>
#include <QJsonDocument>
#include <QJsonObject>
#include <QQmlEngine>
#include <QRunnable>
#include <cstdlib>
#include <functional>

extern "C" {
void mailcore_free(char *);
Engine *mailcore_open(const char *);
char *mailcore_open_error();
void mailcore_close(Engine *);
char *mailcore_call(const Engine *, const char *, const char *);
}

namespace {
QVariantMap take(char *p) {
    if (!p) return {};
    const QByteArray bytes(p);
    mailcore_free(p);
    return QJsonDocument::fromJson(bytes).object().toVariantMap();
}

QVariantMap ask(const Engine *engine, const QByteArray &method, const QByteArray &args) {
    return take(engine ? mailcore_call(engine, method.constData(), args.constData()) : mailcore_open_error());
}

QByteArray json(const QVariantMap &args) { return QJsonDocument(QJsonObject::fromVariantMap(args)).toJson(QJsonDocument::Compact); }

class Job : public QRunnable {
public:
    explicit Job(std::function<void()> f) : m_f(std::move(f)) {}
    void run() override { m_f(); }

private:
    std::function<void()> m_f;
};
} // namespace

MailBackend::MailBackend(const QString &dataDir, const QString &cacheDir, bool webView, QObject *parent)
    : QObject(parent), m_engine(mailcore_open(dataDir.toUtf8().constData())), m_cacheDir(cacheDir), m_webView(webView) {
    // Each waits on the network and not on the processor.
    m_pool.setMaxThreadCount(8);
    // Files handed to other apps last time are of no more use here.
    QDir(cacheDir).removeRecursively();
}

MailBackend::~MailBackend() {
    m_pool.clear();
    // A job uses the engine until it returns. One that is still waiting for a server is not worth the wait:
    // whatever it had to keep is on disk already, or was never done.
    if (!m_pool.waitForDone(1500)) std::_Exit(0);
    mailcore_close(m_engine);
}

QString MailBackend::version() const { return QStringLiteral(APP_VERSION); }

QString MailBackend::policy() const {
    QFile f(QStringLiteral(":/assets/privacy-policy.txt"));
    return f.open(QIODevice::ReadOnly) ? QString::fromUtf8(f.readAll()) : QString();
}

QVariantMap MailBackend::call(const QString &method, const QVariantMap &args) const { return ask(m_engine, method.toUtf8(), json(args)); }

void MailBackend::request(const QString &method, const QVariantMap &args, const QJSValue &done) {
    const Engine *engine = m_engine;
    const int id = ++m_next;
    m_waiting.insert(id, done);
    const QByteArray m = method.toUtf8();
    QByteArray a = json(args);
    m_pool.start(new Job([this, engine, m, a, id]() mutable {
        const QVariantMap answer = ask(engine, m, a);
        a.fill('\0'); // it may have held a password; the copies Qt and QML made on the way here are theirs to drop
        QMetaObject::invokeMethod(this, [this, id, answer]() { answered(id, answer); }, Qt::QueuedConnection);
    }));
}

void MailBackend::answered(int id, const QVariantMap &answer) {
    QJSValue done = m_waiting.take(id);
    QQmlEngine *q = property("engine").value<QQmlEngine *>();
    if (!done.isCallable() || !q) return;
    const QJSValue r = done.call({q->toScriptValue(answer)});
    if (r.isError()) qWarning("%s: %s", qPrintable(r.property("lineNumber").toString()), qPrintable(r.toString()));
}

void MailBackend::copy(const QString &text) const { QGuiApplication::clipboard()->setText(text); }
