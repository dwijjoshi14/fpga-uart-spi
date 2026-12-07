// Second device for the SPI half of the bridge. Any 3.3 V master: ESP32, a 3.3 V
// Arduino, a Raspberry Pi, or a spare microcontroller on a breadboard.
//
// Wiring, common ground, FPGA header is 3.3 V only:
//   bridge spi_sck   pin 27  -> SCK
//   bridge spi_cs_n  pin 25  -> CS, active low
//   bridge spi_mosi  pin 21  -> MOSI
//   bridge spi_miso  pin 19  -> MISO
//
// The slave is mode 0: MOSI is sampled on the rising edge and MISO shifts on the
// falling edge. 500 kHz is used because the design documents a ceiling of
// clock divided by eight, which is 1.5 MHz with the 12 MHz board clock.
//
// Open the serial monitor at 115200 and expect:
//   WHO_AM_I 0x5A
//   DATA wrote 0xA5, read 0xA5
//   STATUS 0x02 (bit 1 set: SPI traffic seen)
// The cross bus check is the other direction: write DATA from the UART host script,
// then watch this sketch read the value back.

#include <SPI.h>

const uint8_t PIN_CS = 10;

uint8_t readRegister(uint8_t addr) {
  SPI.beginTransaction(SPISettings(500000, MSBFIRST, SPI_MODE0));
  digitalWrite(PIN_CS, LOW);
  SPI.transfer(0x80 | (addr & 0x7F));  // bit 7 set means read
  uint8_t value = SPI.transfer(0x00);
  digitalWrite(PIN_CS, HIGH);
  SPI.endTransaction();
  return value;
}

void writeRegister(uint8_t addr, uint8_t value) {
  SPI.beginTransaction(SPISettings(500000, MSBFIRST, SPI_MODE0));
  digitalWrite(PIN_CS, LOW);
  SPI.transfer(addr & 0x7F);           // bit 7 clear means write
  SPI.transfer(value);
  digitalWrite(PIN_CS, HIGH);
  SPI.endTransaction();
}

void setup() {
  Serial.begin(115200);
  unsigned long start = millis();
  while (!Serial && (millis() - start) < 3000) {
    // wait for the USB serial port, but do not hang on boards without one
  }
  pinMode(PIN_CS, OUTPUT);
  digitalWrite(PIN_CS, HIGH);
  SPI.begin();
  delay(100);

  Serial.println();
  Serial.println("SPI check against the UART and SPI bridge");

  uint8_t identity = readRegister(0x00);
  Serial.print("WHO_AM_I 0x");
  Serial.println(identity, HEX);
  if (identity != 0x5A) {
    Serial.println("FAIL: expected 0x5A. Check wiring, ground, and that CS is on pin 25.");
  }

  writeRegister(0x03, 0xA5);
  uint8_t data = readRegister(0x03);
  Serial.print("DATA wrote 0xA5, read 0x");
  Serial.println(data, HEX);
  if (data != 0xA5) {
    Serial.println("FAIL: data did not survive. Check MOSI on pin 21.");
  }

  uint8_t status = readRegister(0x02);
  Serial.print("STATUS 0x");
  Serial.println(status, HEX);

  Serial.println("Watching DATA every 2 s. Write it from the UART side to prove one register bank.");
}

void loop() {
  uint8_t data = readRegister(0x03);
  Serial.print("DATA 0x");
  Serial.println(data, HEX);
  delay(2000);
}
