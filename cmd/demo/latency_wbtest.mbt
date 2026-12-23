///|
test "nearest rank keeps the smallest, median and tail in range" {
  assert_eq(nearest_rank([42.0], 99), 42.0)
  let samples = Array::makei(100, index => (index + 1).to_double())
  assert_eq(nearest_rank(samples, 50), 50.0)
  assert_eq(nearest_rank(samples, 95), 95.0)
  assert_eq(nearest_rank(samples, 99), 99.0)
  assert_eq(nearest_rank([1.0, 2.0, 3.0, 4.0], 50), 2.0)
}
