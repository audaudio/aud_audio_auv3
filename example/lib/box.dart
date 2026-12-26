// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'package:flutter/widgets.dart';

// #############################################################################
/// A colored box with a label: a button or a key of the editor.
class Box extends StatelessWidget {
  /// Creates a box with [label].
  const Box({
    super.key,
    required this.label,
    this.highlighted = false,
    this.tall = false,
  });

  /// The text in the box.
  final String label;

  /// Whether the box stands out, e.g. as the preset that plays.
  final bool highlighted;

  /// Whether the box is as tall as a key.
  final bool tall;

  @override
  Widget build(BuildContext context) => Container(
    width: tall ? 64 : null,
    height: tall ? 120 : 44,
    padding: const EdgeInsets.symmetric(horizontal: 16),
    alignment: Alignment.center,
    color: highlighted ? const Color(0xFFFFB000) : const Color(0xFF2E5A8C),
    child: Text(label),
  );
}
