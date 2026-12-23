// The Rust core (core/) for QML: `call` for what is answered from the phone, `request` for what asks a
// server or takes a while. Arguments and answers are the core's own JSON; nothing is decided here.
#pragma once
#include <QHash>
#include <QJSValue>
#include <QObject>
#include <QString>
#include <QThreadPool>
#include <QVariant>

struct Engine;

class MailBackend : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString version READ version CONSTANT)
    Q_PROPERTY(QString policy READ policy CONSTANT)
    Q_PROPERTY(QString cacheDir READ cacheDir CONSTANT)
    Q_PROPERTY(bool webView MEMBER m_webView CONSTANT)
public:
    MailBackend(const QString &dataDir, const QString &cacheDir, bool webView, QObject *parent = nullptr);
    ~MailBackend() override;

    QString version() const;
    QString policy() const;
    QString cacheDir() const { return m_cacheDir; }

    Q_INVOKABLE QVariantMap call(const QString &method, const QVariantMap &args) const;
    // `done` is called with the answer, on this thread.
    Q_INVOKABLE void request(const QString &method, const QVariantMap &args, const QJSValue &done);
    Q_INVOKABLE void copy(const QString &text) const;

private:
    Engine *m_engine;
    QString m_cacheDir;
    bool m_webView;
    void answered(int id, const QVariantMap &answer);
    QThreadPool m_pool;
    // QML's functions stay on this thread; a job carries only the number of the one that is waiting.
    QHash<int, QJSValue> m_waiting;
    int m_next = 0;
};
