import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    property alias cfg_launchCommand: launchCommand.text

    Kirigami.FormLayout {
        QQC2.TextField {
            id: launchCommand
            Kirigami.FormData.label: "Commande de lancement :"
            placeholderText: "Automatique (~/.local/bin/poulplan ou Flatpak)"
        }
    }
}
