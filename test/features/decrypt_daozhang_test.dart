import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('解密道长仓库Pro的 localStorage 密文', () async {
    final rule = HikerRule(
      id: 'test_daozhang',
      title: '道长仓库Pro',
      url: 'hiker://empty',
      findRule: 'js:setResult([]);',
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    const c1 = "jwUKwNTiPGcWSLCXB5XtAXwb6LQbVyHD+0XJ7l07ce0=";
    const c2 = "4C0YxRYnGCYkgFRXtpl/Cz5zL5hh4jCCztb+ng+WokymQ8oUrzS9lA8yxC5aFadnSEmyHKMbraflRqXCnNRHDlk6ue8yHTO16lBPrpwgs5jf0PhrAtoTJIE0ZHn9mKaQ4Jd2erqb4I55beWIeugKsDs211SzINQ5yJgSh1dVuNzzxRGJg40FmTuVmXVfN1xg2WIGHBEmkVnGxmORhPONA+Q5VwPmdp41/hze3eIsUvho7VCBgK4raJmPalIRBBVlCVgn8FkWmfKqZo+VW+oBcH7hrcrsSlCSjBangT/7syWHxKYhehU0kaMYjnWFg1Em0cmNRtomCsHz1B8q32OeQHoawdWxzKOaMHOXDBjRojA8E/ah0WROyziqRSxl/m8dhBd0f9phYz/5SU/zJD52X/9EC16WVVdpSW33akRHRslPpRlTWF9+AyRmRw0eZOEs1o9QMPAQUfAxbYyFHgztw/O2dJRpHyTmiBiaaqTcivx6v9zyvBz04wI1AaSCui+dTuU3lu5xdEt3Ajt6Z3iDXOVcEP0EDF7474PQU6JEZuwe97Sch4bi1wB1XHZSfItdlYYoGed3LLpbmDAIRciv0rAop8VmQcTt2K3Lfh1RDYY0YtvRcH49OvpDRH/xa5Fc8MY3DrFoA7qcoF4eCgiVBfBgJR68+LpQK7tOkg8k9ec+3NSxJThcl8d6yNwxT9Tk17zeJgd6MoyYZIpWQLlF6YvbOdEWhjmnA78wC0hWz+Xm6hQMSqtFw+bhFf7cBGU3aatPFmdCY2EdXfh0IYW85wdOyMfiwW7/vVTp9iE00I3F09wGHkGKhVbLueAkYe7zzJXR7thaFor6H7qLmJjbRQk9e";

    final res = await engine.executeCode('''
      js:
      var r1 = evalPrivateJS("$c1");
      var r2 = evalPrivateJS("$c2");
      setResult([
        { title: "R1: " + (typeof KEYS !== 'undefined' ? JSON.stringify(KEYS) : 'KEYS undefined') },
        { title: "R2: " + (typeof LocalStorage !== 'undefined' ? 'LocalStorage defined' : 'LocalStorage undefined') }
      ]);
    ''');

    for (final it in res) {
      print(it.title);
    }

    engine.dispose();
  });
}
