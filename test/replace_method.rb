# frozen_string_literal: true

# Replaces a method of an object for one block. Written out rather than using
# minitest/mock, which newer minitest no longer ships.
def replace_method(object, name, fake)
  original = object.method(name)
  object.define_singleton_method(name) { |*args, &block| fake.call(*args, &block) }
  yield
ensure
  object.define_singleton_method(name, original)
end
