// SPDX-License-Identifier: GPL-3.0-or-later
/// Erfundene Bilder fuer die Attrappe (Vorfuehrung, Tests, Bildschirmfotos):
/// Profilbilder als Umriss (keine echten Personen) und zwei gezeichnete Bilder
/// fuer geteilte Medien. Klein gehalten, als base64 im Code.
library;

import 'dart:convert';
import 'dart:typed_data';

/// Profilbild Hans Beispiel (blau).
const attrappeBildHans = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAsklEQVR42u3YwRGAIAxE0W3GyizbDrQHx7MHEQ3KAn8mBfx3S6Jp3poeAQAAAAAAAAAAAABwmmXdr8YdkEj/iKGf04szVKu+lEEV64sYhgcE6+OGsQFF6oMGAAAAAAAAgFWiZQDr9M5Fxk3cyVeik78Qr0UAAACwTv+dHmTIp/6dQT7p7xgyrH9kkGd9vkG29ZkGOdfnGHoHVK+/Nci/Pm3oF2BVnzAA8AQY1l8ZAAAIAg48GANj8xqgSAAAAABJRU5ErkJggg==';

/// Profilbild Lena Probst (rot).
const attrappeBildLena = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAs0lEQVR42u3YsRGAMAwEwS+D5miVdiiAlICYAGOQwW/7ZlTAbSZJyzQ3PQIAAAAAAAAAAAAA4DT7ul2NOyCR/hFDP6cXZ6hWfSmDKtYXMQwPCNbHDWMDitQHDQAAAAAAAACrRMsA1umNi4ybuJOvRCd/IV6LAAAAYJ3+Oz3IkE/9O4N80t8xZFj/yCDP+nyDbOszDXKuzzH0Dqhef2uQf33a0C/Aqj5hAOAJMKy/MgAAEAQce9KybPoUkvYAAAAASUVORK5CYII=';

/// Profilbild Erika Muster (gruen).
const attrappeBildErika = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAs0lEQVR42u3YsRGAMAwEwW+CcuiNQslpgoCYAGOQwW/7ZlTAbSZJ0zI3PQIAAAAAAAAAAAAA4DTrvl2NOyCR/hFDP6cXZ6hWfSmDKtYXMQwPCNbHDWMDitQHDQAAAAAAAACrRMsA1umNi4ybuJOvRCd/IV6LAAAAYJ3+Oz3IkE/9O4N80t8xZFj/yCDP+nyDbOszDXKuzzH0Dqhef2uQf33a0C/Aqj5hAOAJMKy/MgAAEAQcjqAipEFN0B0AAAAASUVORK5CYII=';

/// Landschaft mit Sonne (160×120).
const attrappeBildLandschaft = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAKAAAAB4CAIAAAD6wG44AAACGklEQVR42u3bQXEbQRCG0Z+EA0AYTCkwgiB0AiNMwsAn+5RDylFZq52e2Z5X9QFQz7u1evPj1x81Lp4AsAALsAALsAALMGABFmABFmABFmDAAqwHevv9cj/AbWkrmQHP1C0wBjxZd7Qx4Pm6Q40BL6E7zhjwKrqDjAEDVpXuCGPAgAUYMGDAgAEDBgwYMGDAAizAjO2iAQP2fzBgFx2A3WTJVaXcRcuXDfJtkgALsAADFmABFmABFmABBizAAizAAizAAgxYd7v9vH09wD1dl5UGfLLrasyAR9Euwgx4LO10ZsBFurOYg7Y+wJ11i5mDtrdx6PZmDtrexqHb2zh0ezOHbm/joO1tHLq9jUO3N3Po9jbOmncIaM8yzrK3JnRPMc7K90R0n9fJ4jdjdJ8EyiVOA9Ee1slVzj/pHtPJhU586R4AyuUuubk+pJPbjL846JYZp379TbeSOcWr0WN9+/76aRtC/u8pPjoBeArznZH2kf7KI3zKnFv5dvRc2vbMjz7CP8apX56NoG3J/Mwj/GVO/fJsHG0b5rMe4aPMWqGNo7008+kvkLmLtBGoFzUeNH4azNCAedzgaU+7uPHoqbOJ7prMBfNmH9qljMuGzW66KzBXjpkNaSca18+YPWmnME+ZLpvr1jBPnCtohxpPHypoBzEvMk7Qni691BR5dJj2roel1/zx2RBsqwADFmABFmABFmABBqw2vQNRLOJWEp7s7gAAAABJRU5ErkJggg==';

/// Haus (120×120).
const attrappeBildHaus = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAHgAAAB4CAIAAAC2BqGFAAABZklEQVR42u3YoU2EURSE0emACiiDHlAYBE1gcFsbDVAHhgZWQxB4wibL/e+77ySfHnHk5PXjUwUFAWjQAg0aNAXQoAUaNGgKoEELNGjQAg1aoEFfrafHB9AVyj+BrlBezjrrKq9lnaWVF7LO6sqrWGeA8hLWmaHc3zpjlJtbZ5JyZ+sMU25rnXnKPa0zUrmhdaYqd7POYOVW1pmt3Mc645WbWGcH5Q7W2UT5cOvso3ysdbZSPtA6uykfZZ0NlQ+xzp7K9dbZVrnYOjsrV1pnc+Uy61CusQ7lGutQrrH+R+j32/sVAw0aNGjQoEGDBg0aNGjQRdBf57e/dJHRVTZBgwYNGjRo0KBBgwYNGjRo0KBBe+/cpKBBgwYNegb06e7m90CDBg0aNGjQoEGDBg0aNGjQoEGDBg0aNGjQoEGDBg0aNGjQhdCnl2cVBBo0aIEGDRoBaNACDRo0BdCgBRo0aAqgQevSvgEDeux8QBDJqQAAAABJRU5ErkJggg==';

/// Bytes einer data:-URL.
Uint8List attrappeBytes(String dataUrl) => UriData.parse(dataUrl).contentAsBytes();

/// Kleines PDF (eine leere Seite) als geteilte Datei.
final attrappePdf = Uint8List.fromList(utf8.encode('%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n'
    '2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 595 842]>>endobj\n'
    'trailer<</Root 1 0 R>>\n%%EOF\n'));
