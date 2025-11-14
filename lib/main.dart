import 'dart:convert';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

void main() {
  runApp(const ControlSystemApp());
}

class ControlSystemApp extends StatelessWidget {
  const ControlSystemApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'S_C_System',
      home: ControlSystemPage(),
    );
  }
}

class ControlSystemPage extends StatefulWidget {
  const ControlSystemPage({super.key});

  @override
  State<ControlSystemPage> createState() => _ControlSystemPageState();
}

class _ControlSystemPageState extends State<ControlSystemPage> {
  BluetoothDevice? _device;
  bool _isConnected = false;
  bool _isConnecting = false;
  StreamSubscription<List<int>>? _dataSubscription;

  // Data storage
  List<double> voltages = [0.0, 0.0, 0.0];
  List<String> batteryStates = [
    "S",
    "S",
    "S",
  ]; // C=Charging, D=Discharging, S=Standby
  List<int> relayChargeStates = [0, 0, 0];
  List<int> relayDischargeStates = [0, 0, 0];
  String activeInfo = "CH_0,DS_0";
  String rawData = "Waiting for data...";

  // Bluetooth Serial UUID
  final String serviceUuid = "00001101-0000-1000-8000-00805f9b34fb";

  @override
  void initState() {
    super.initState();
    _initBluetooth();
  }

  @override
  void dispose() {
    _dataSubscription?.cancel();
    _disconnect();
    super.dispose();
  }

  Future<void> _initBluetooth() async {
    await Permission.bluetooth.request();
    await Permission.bluetoothConnect.request();
    await Permission.bluetoothScan.request();
    await Permission.location.request();
  }

  Future<void> connectToBT04() async {
    if (_isConnecting) return;

    setState(() {
      _isConnecting = true;
      _isConnected = false;
    });

    print("🔍 Scanning for BT04-A...");

    try {
      await FlutterBluePlus.stopScan();
      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 10));

      FlutterBluePlus.scanResults.listen((results) async {
        for (ScanResult r in results) {
          String deviceName = r.device.platformName;
          print("Found device: $deviceName");

          if (deviceName.contains("BT04-A") ||
              deviceName.contains("HC-06") ||
              deviceName.contains("linvor")) {
            print("✅ Found Bluetooth Module: $deviceName");
            await FlutterBluePlus.stopScan();

            setState(() {
              _device = r.device;
            });

            try {
              await _device!.connect(autoConnect: false);
              print("🔗 Connected to $deviceName");

              setState(() {
                _isConnected = true;
                _isConnecting = false;
              });

              List<BluetoothService> services = await _device!
                  .discoverServices();
              _setupDataStream(services);
            } catch (e) {
              print("❌ Connection error: $e");
              setState(() {
                _isConnecting = false;
              });
            }
            break;
          }
        }
      });
    } catch (e) {
      print("❌ Scan error: $e");
      setState(() {
        _isConnecting = false;
      });
    }
  }

  void _setupDataStream(List<BluetoothService> services) {
    for (var service in services) {
      print("Service: ${service.uuid}");

      for (var characteristic in service.characteristics) {
        print("Characteristic: ${characteristic.uuid}");

        // Subscribe to notifications for data reception
        if (characteristic.properties.notify) {
          _dataSubscription = characteristic.onValueReceived.listen((value) {
            _processReceivedData(value);
          });
          characteristic.setNotifyValue(true);
        }

        // Also setup for read characteristics
        if (characteristic.properties.read) {
          _setupPeriodicReading(characteristic);
        }
      }
    }
  }

  void _setupPeriodicReading(BluetoothCharacteristic characteristic) {
    Timer.periodic(const Duration(seconds: 2), (timer) async {
      if (!_isConnected) {
        timer.cancel();
        return;
      }
      try {
        await characteristic.read();
      } catch (e) {
        print("Read error: $e");
      }
    });
  }

  void _processReceivedData(List<int> data) {
    if (data.isNotEmpty) {
      String receivedString = utf8.decode(data);
      print("📩 Received: $receivedString");

      setState(() {
        rawData = receivedString;
      });

      _parseData(receivedString);
    }
  }

  List<bool> espConnected = [false, false, false];
  void _parseData(String data) {
    try {
      List<String> parts = data.split(',');

      for (String part in parts) {
        if (part.startsWith('BATT1:')) {
          voltages[0] =
              double.tryParse(
                part.replaceAll('BATT1:', '').replaceAll('V', ''),
              ) ??
              0.0;
        } else if (part.startsWith('BATT2:')) {
          voltages[1] =
              double.tryParse(
                part.replaceAll('BATT2:', '').replaceAll('V', ''),
              ) ??
              0.0;
        } else if (part.startsWith('BATT3:')) {
          voltages[2] =
              double.tryParse(
                part.replaceAll('BATT3:', '').replaceAll('V', ''),
              ) ??
              0.0;
        } else if (part.startsWith('CONN:')) {
          String connData = part.replaceAll('CONN:', '');
          if (connData.length >= 3) {
            espConnected[0] = connData[0] == '1';
            espConnected[1] = connData[1] == '1';
            espConnected[2] = connData[2] == '1';
          }
        }
        // ... rest of your existing parsing code
      }

      setState(() {});
    } catch (e) {
      print("Parse error: $e");
    }
  }

  Future<void> sendCommand(String command) async {
    if (_device == null || !_isConnected) return;

    try {
      List<BluetoothService> services = await _device!.discoverServices();
      for (var service in services) {
        for (var characteristic in service.characteristics) {
          if (characteristic.properties.write) {
            await characteristic.write(utf8.encode(command + '\n'));
            print("📤 Sent: $command");
            break;
          }
        }
      }
    } catch (e) {
      print("Send error: $e");
    }
  }

  Future<void> _disconnect() async {
    _dataSubscription?.cancel();
    if (_device != null) {
      await _device!.disconnect();
    }
    setState(() {
      _isConnected = false;
      _isConnecting = false;
    });
  }

  String getBatteryStatus(int index) {
    String state = batteryStates[index];
    if (state == "C") return "Charging 🔋";
    if (state == "D") return "Discharging ⚡";
    return "Standby 💤";
  }

  Color getBatteryColor(int index) {
    String state = batteryStates[index];
    if (state == "C") return Colors.green;
    if (state == "D") return Colors.orange;
    return Colors.blue;
  }

  String getVoltageStatus(double voltage) {
    if (voltage > 13.0) return "Full";
    if (voltage > 12.0) return "Good";
    if (voltage > 11.0) return "Low";
    return "Critical";
  }

  Color getVoltageColor(double voltage) {
    if (voltage > 13.0) return Colors.green;
    if (voltage > 12.0) return Colors.blue;
    if (voltage > 11.0) return Colors.orange;
    return Colors.red;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Battery Management System"),
        backgroundColor: Colors.blue,
        actions: [
          if (_isConnected)
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: () => sendCommand("STATUS"),
            ),
          IconButton(
            icon: Icon(_isConnected ? Icons.link : Icons.link_off),
            onPressed: _isConnected ? _disconnect : connectToBT04,
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            // Connection Status
            Card(
              child: ListTile(
                leading: Icon(
                  _isConnected
                      ? Icons.bluetooth_connected
                      : Icons.bluetooth_disabled,
                  color: _isConnected ? Colors.green : Colors.red,
                ),
                title: Text(
                  _isConnected ? "Connected to BT04-A" : "Disconnected",
                ),
                subtitle: Text(
                  _isConnecting
                      ? "Connecting..."
                      : "Tap to ${_isConnected ? 'disconnect' : 'connect'}",
                ),
                trailing: Text(
                  activeInfo,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                onTap: _isConnected ? _disconnect : connectToBT04,
              ),
            ),

            const SizedBox(height: 20),

            if (_isConnected) ...[
              // Active Status
              Card(
                color: Colors.blue[50],
                child: Padding(
                  padding: const EdgeInsets.all(12.0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      Column(
                        children: [
                          const Text(
                            "Charging",
                            style: TextStyle(fontSize: 12),
                          ),
                          Text(
                            "BAT ${activeInfo.contains("CH_1")
                                ? "1"
                                : activeInfo.contains("CH_2")
                                ? "2"
                                : activeInfo.contains("CH_3")
                                ? "3"
                                : "0"}",
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      Column(
                        children: [
                          const Text(
                            "Discharging",
                            style: TextStyle(fontSize: 12),
                          ),
                          Text(
                            "BAT ${activeInfo.contains("DS_1")
                                ? "1"
                                : activeInfo.contains("DS_2")
                                ? "2"
                                : activeInfo.contains("DS_3")
                                ? "3"
                                : "0"}",
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 10),

              // Battery Voltages
              const Text(
                "Battery Status",
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),

              Expanded(
                flex: 3,
                child: ListView.builder(
                  itemCount: 3,
                  itemBuilder: (context, index) {
                    String status = "";
                    Color statusColor = Colors.grey;

                    if (!espConnected[index]) {
                      status = "Disconnected ❌";
                      statusColor = Colors.red;
                    } else if (batteryStates[index] == "C") {
                      status = "Charging 🔋";
                      statusColor = Colors.green;
                    } else if (batteryStates[index] == "D") {
                      status = "Discharging ⚡";
                      statusColor = Colors.orange;
                    } else {
                      status = "Standby 💤";
                      statusColor = Colors.blue;
                    }

                    return Card(
                      elevation: 4,
                      margin: const EdgeInsets.symmetric(vertical: 5),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: statusColor,
                          child: Text(
                            "B${index + 1}",
                            style: TextStyle(color: Colors.white),
                          ),
                        ),
                        title: Text(
                          espConnected[index]
                              ? "Voltage: ${voltages[index].toStringAsFixed(2)} V"
                              : "Voltage: --.-- V", // Show -- when disconnected
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(status),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              "CH: ${relayChargeStates[index] == 1 ? 'ON' : 'OFF'}",
                            ),
                            Text(
                              "DS: ${relayDischargeStates[index] == 1 ? 'ON' : 'OFF'}",
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),

              // System Info
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        "System Data:",
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        "Raw: $rawData",
                        style: const TextStyle(
                          fontFamily: 'Monospace',
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ] else if (_isConnecting) ...[
              const Expanded(
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 20),
                      Text("Searching for BT04-A..."),
                      Text(
                        "Make sure Bluetooth module is powered on",
                        style: TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
            ] else ...[
              const Expanded(
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.bluetooth, size: 64, color: Colors.grey),
                      SizedBox(height: 20),
                      Text("Tap connect to start"),
                      Text(
                        "Looking for BT04-A module",
                        style: TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      floatingActionButton: _isConnected
          ? FloatingActionButton(
              onPressed: () => sendCommand("STATUS"),
              child: const Icon(Icons.refresh),
              tooltip: 'Refresh Status',
            )
          : null,
    );
  }
}
