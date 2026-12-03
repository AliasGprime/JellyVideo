import 'package:flutter/widgets.dart';

/// Largeur à partir de laquelle on passe à la mise en page « ordinateur » :
/// barre latérale à gauche et contenu au centre.
const double wideBreakpoint = 900;

bool isWide(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= wideBreakpoint;
