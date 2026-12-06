"""List models for QML, and Wi-Fi through NetworkManager's nmcli."""

from PySide6.QtCore import Property, QAbstractListModel, QModelIndex, QProcess, QProcessEnvironment, Qt, QTimer, Signal, Slot


class DictModel(QAbstractListModel):
    """Rows are dicts; every key is a QML role. `count` and `get(i)` match the
    ListModel API the screens were written against."""

    countChanged = Signal()

    def __init__(self, keys, parent=None):
        super().__init__(parent)
        self._keys = list(keys)
        self._rows = []

    def rowCount(self, parent=QModelIndex()):
        return len(self._rows)

    def roleNames(self):
        return {Qt.UserRole + i: key.encode() for i, key in enumerate(self._keys)}

    def data(self, index, role=Qt.DisplayRole):
        slot = role - Qt.UserRole
        if index.isValid() and 0 <= index.row() < len(self._rows) and 0 <= slot < len(self._keys):
            return self._rows[index.row()].get(self._keys[slot])
        return None

    @Slot(int, result="QVariantMap")
    def get(self, row):
        return dict(self._rows[row]) if 0 <= row < len(self._rows) else {}

    @Property(int, notify=countChanged)
    def count(self):
        return len(self._rows)

    def rows(self):
        return self._rows

    def reset(self, rows):
        self.beginResetModel()
        self._rows = [dict(row) for row in rows]
        self.endResetModel()
        self.countChanged.emit()


def parse_scan(text):
    best = {}
    for line in text.splitlines():
        values = line.split(':', 3)
        if len(values) != 4 or not values[3] or not values[0].isdigit():
            continue
        strength, security, in_use, ssid = values
        entry = {"ssid": ssid, "strength": int(strength), "secured": security.strip() not in ('', '--'), "active": in_use == "*"}
        prior = best.get(ssid)
        if prior is None or (entry['active'], entry['strength']) > (prior['active'], prior['strength']):
            best[ssid] = entry
    return sorted(best.values(), key=lambda e: (not e["active"], -e["strength"]))


def parse_devices(text):
    devices = [line.split(':') for line in text.splitlines()]
    ethernet = any(len(row) >= 2 and row[0] == 'ethernet' and row[1] == 'connected' for row in devices)
    wifi = any(len(row) >= 2 and row[0] == 'wifi' and row[1] == 'connected' for row in devices)
    available = any(row[0] == 'wifi' for row in devices)
    return ethernet, wifi, available


class WifiModel(DictModel):
    availableChanged = Signal()
    scanningChanged = Signal()
    connectingChanged = Signal()
    networkConnectedChanged = Signal()
    ethernetConnectedChanged = Signal()
    errorMessageChanged = Signal()
    passwordRejectedChanged = Signal()
    connectionSucceeded = Signal()
    connectionFailed = Signal(str)

    def __init__(self, parent=None):
        super().__init__(["ssid", "strength", "secured", "active"], parent)
        self._available = False
        self._scanning = False
        self._connecting = False
        self._network_connected = False
        self._ethernet_connected = False
        self._error = ""
        self._password_rejected = False
        self._scan_enabled = False
        self._scan_timer = QTimer(self)
        self._scan_timer.setInterval(5000)
        self._scan_timer.setSingleShot(True)
        self._scan_timer.timeout.connect(self.requestScan)
        self.scanningChanged.connect(self._schedule_scan)
        self.connectingChanged.connect(self._schedule_scan)
        self._scanner = QProcess(self)
        self._scanner.finished.connect(self._scanned)
        self._scanner.errorOccurred.connect(lambda error: self._start_failed(error, self._scanned))
        self._job = QProcess(self)
        self._job.finished.connect(self._joined)
        self._job.errorOccurred.connect(lambda error: self._start_failed(error, self._joined))
        self._poller = QProcess(self)
        self._poller.finished.connect(self._polled)
        self._poller.errorOccurred.connect(lambda _: self._set("_error", self.errorMessageChanged, "NetworkManager is unavailable."))
        environment = QProcessEnvironment.systemEnvironment()
        environment.insert('LC_ALL', 'C.UTF-8')
        for process in (self._scanner, self._job, self._poller):
            process.setProcessEnvironment(environment)
        timer = QTimer(self)
        timer.timeout.connect(self.poll)
        timer.start(3000)
        self.poll()

    available = Property(bool, lambda self: self._available, notify=availableChanged)
    scanning = Property(bool, lambda self: self._scanning, notify=scanningChanged)
    connecting = Property(bool, lambda self: self._connecting, notify=connectingChanged)
    networkConnected = Property(bool, lambda self: self._network_connected, notify=networkConnectedChanged)
    ethernetConnected = Property(bool, lambda self: self._ethernet_connected, notify=ethernetConnectedChanged)
    errorMessage = Property(str, lambda self: self._error, notify=errorMessageChanged)
    passwordRejected = Property(bool, lambda self: self._password_rejected, notify=passwordRejectedChanged)

    def _set(self, name, signal, value):
        if getattr(self, name) != value:
            setattr(self, name, value)
            signal.emit()

    def poll(self):
        if self._poller.state() == QProcess.NotRunning:
            self._poller.start("nmcli", ["--wait", "10", "-t", "-f", "TYPE,STATE", "device"])

    def _polled(self, code, _status):
        text = bytes(self._poller.readAllStandardOutput()).decode(errors='replace')
        ethernet, wifi, available = parse_devices(text if code == 0 else '')
        self._set("_available", self.availableChanged, available)
        self._set("_network_connected", self.networkConnectedChanged, ethernet or wifi)
        self._set("_ethernet_connected", self.ethernetConnectedChanged, ethernet)
        if not self._available:
            self._scan_timer.stop()
        elif self._scan_enabled and not self._scanning and not self._scan_timer.isActive():
            self.requestScan()

    def setScanEnabled(self, enabled):
        self._scan_enabled = enabled
        self._scan_timer.stop()
        if enabled:
            self.requestScan()

    def _schedule_scan(self):
        self._scan_timer.stop()
        if self._scan_enabled and self._available and not self._scanning and not self._connecting:
            self._scan_timer.start()

    @Slot()
    def requestScan(self):
        if not self._scan_enabled or not self._available or self._connecting or self._scanner.state() != QProcess.NotRunning:
            return
        self._set("_scanning", self.scanningChanged, True)
        self._set("_error", self.errorMessageChanged, "")
        self._scanner.start("nmcli", ["--wait", "15", "-t", "--escape", "no", "-f", "SIGNAL,SECURITY,IN-USE,SSID", "device", "wifi", "list", "--rescan", "yes"])

    def _scanned(self, code, _status):
        text = bytes(self._scanner.readAllStandardOutput()).decode(errors='replace')
        # An older scan must not replace the state of a new connection.
        if self._scan_enabled and not self._connecting:
            if code:
                self._set("_error", self.errorMessageChanged, 'Could not scan for Wi-Fi networks.')
            else:
                self.reset(parse_scan(text))
        self._set("_scanning", self.scanningChanged, False)

    @Slot(str, str)
    def connectToNetwork(self, ssid, password):
        if not ssid or self._job.state() != QProcess.NotRunning:
            return
        self._ssid = ssid
        self._set("_connecting", self.connectingChanged, True)
        self._set("_error", self.errorMessageChanged, "")
        self._set("_password_rejected", self.passwordRejectedChanged, False)
        secret = ["password", password] if password else []
        self._job.start("nmcli", ["--wait", "45", "device", "wifi", "connect", self._ssid, *secret])

    def _joined(self, code, _status):
        self._set("_connecting", self.connectingChanged, False)
        if code == 0:
            self.reset({**row, 'active': row['ssid'] == self._ssid} for row in self._rows)
            self._set("_network_connected", self.networkConnectedChanged, True)
            self.connectionSucceeded.emit()
            return
        rejected = b"Secrets were required" in bytes(self._job.readAllStandardError())
        self._set("_password_rejected", self.passwordRejectedChanged, rejected)
        self._set("_error", self.errorMessageChanged, "Could not join the network.")
        self.connectionFailed.emit(self._error)

    def _start_failed(self, error, finished):
        if error == QProcess.FailedToStart:
            finished(1, QProcess.CrashExit)
            self._set("_error", self.errorMessageChanged, "NetworkManager could not be started.")

    def close(self):
        self._scan_enabled = False
        for timer in self.findChildren(QTimer):
            timer.stop()
        for process in (self._scanner, self._job, self._poller):
            if process.state() != QProcess.NotRunning:
                process.kill()
                process.waitForFinished(1000)
