///|
test "reject duplicate options in either order even if values agree" {
  for
    (command, flag, a, b) in [
      ("validate", "--input", "order2", "order3"),
      ("batch", "--plan", "original", "changed"),
      ("plan", "--output", "first", "second"),
      ("batch", "--stock-strategy", "new-first", "best-fit"),
      ("plan", "--cut-strategy", "vertical-first", "horizontal-first"),
    ] {
    for (first, second) in [(a, b), (b, a), (a, a)] {
      guard parse_opts([command, flag, first, "--force", flag, second])
        is Err(message) else {
        fail("accepted duplicate \{flag}")
      }
      assert_true(message.contains("Duplicate"))
      assert_true(message.contains(flag))
    }
  }
  for flag in ["--force", "--compact"] {
    assert_true(parse_opts(["plan", flag, flag]) is Err(_))
  }
}

///|
test "path options require values and do not consume flags as filenames" {
  for flag in ["--input", "--plan", "--output"] {
    for next in ["", "--force", "--compact", "--plan", "-v", "-h"] {
      guard parse_opts(["validate", flag, next]) is Err(message) else {
        fail("accepted \{next} after \{flag}")
      }
      assert_true(message.contains("Missing value for " + flag))
    }
  }
  assert_true(
    parse_opts(["plan", "--output", "./--force"])
    is Ok({ output: Some("./--force"), force: false, .. }),
  )
}

///|
test "only consumers of external plans and ledgers accept --plan" {
  for command in ["check", "plan", "compare"] {
    guard parse_opts([command, "--input", "order", "--plan", "plan"])
      is Err(message) else {
      fail("ignored --plan on \{command}")
    }
    assert_true(message.contains("--plan"))
  }
  for command in ["validate", "svg", "replay", "batch"] {
    let args = [command, "--plan", "plan", "--input", "order"]
    assert_true(
      parse_opts(args) is Ok({ input: Some("order"), plan: Some("plan"), .. }),
    )
  }
  assert_true(
    parse_opts(["batch", "--plan", "ledger"])
    is Ok({ input: None, plan: Some("ledger"), .. }),
  )
}
