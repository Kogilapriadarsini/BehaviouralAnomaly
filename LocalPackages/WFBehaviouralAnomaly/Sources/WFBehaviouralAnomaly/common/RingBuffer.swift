struct RingBuffer<Element> {
  private let capacity: Int
  private var items: [Element] = []
  private var head = 0
  init(capacity: Int) { self.capacity = max(1, capacity) }
  mutating func append(_ value: Element) {
    if items.count < capacity {
      items.append(value)
      return
    }
    items[head] = value
    head = (head + 1) % capacity
  }
  var values: [Element] { head == 0 ? items : Array(items[head...] + items[..<head]) }
  var last: Element? { head == 0 ? items.last : items[head - 1] }
  mutating func clear() {
    items = []
    head = 0
  }
}
