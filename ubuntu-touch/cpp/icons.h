// image://icon/<name>/<rrggbb>: an icon of assets/icons in one colour. Without the colour, as it was drawn.
#pragma once
#include <QFile>
#include <QImage>
#include <QPainter>
#include <QQuickImageProvider>
#include <QSvgRenderer>

class Icons : public QQuickImageProvider {
public:
    Icons() : QQuickImageProvider(QQuickImageProvider::Image) {}
    QImage requestImage(const QString &id, QSize *size, const QSize &wanted) override {
        const QStringList parts = id.split('/');
        QFile f(":/assets/icons/" + parts.value(0) + ".svg");
        if (!f.open(QIODevice::ReadOnly)) return {};
        QByteArray svg = f.readAll();
        if (parts.size() > 1) svg.replace("#000000", "#" + parts[1].toLatin1());
        QSvgRenderer r(svg);
        QImage image(wanted.isValid() && !wanted.isEmpty() ? wanted : QSize(24, 24), QImage::Format_ARGB32_Premultiplied);
        image.fill(Qt::transparent);
        QPainter p(&image);
        p.setRenderHint(QPainter::Antialiasing);
        r.render(&p);
        if (size) *size = image.size();
        return image;
    }
};
