import 'package:flutter_test/flutter_test.dart';
import 'package:tufapp/core/cdn_image_sizes.dart';

/// Icons are shown small, so the CDN's 64 / 128 px copies are loaded instead of the original (like the website).
void main() {
  const icon = 'https://api.tuforums.com/cdn/images/difficulty_icon/37185bb5-fff9-41e3-b0ad-dddda38947c9/original';
  const tag = 'https://api.tuforums.com/cdn/images/TAG_ICON/4fd6e996-a2a7-421b-b269-2317c4256c23/original';
  const avatar = 'https://api.tuforums.com/cdn/images/profile/dd0ac4ac-a125-48a3-b906-51b335fe2250/original';

  test('필요한 크기보다 크거나 같은 가장 작은 사본을 고른다', () {
    expect(CdnImageSizes.fitting(icon, 40), icon.replaceFirst('/original', '/small'));
    expect(CdnImageSizes.fitting(icon, 64), icon.replaceFirst('/original', '/small'));
    expect(CdnImageSizes.fitting(icon, 96), icon.replaceFirst('/original', '/medium'));
    expect(CdnImageSizes.fitting(icon, 200), icon, reason: '사본이 다 작으면 원본');
    expect(CdnImageSizes.fitting(tag, 40), tag.replaceFirst('/original', '/small'), reason: '대문자 종류 이름도');
    expect(CdnImageSizes.fitting(avatar, 56), avatar.replaceFirst('/original', '/thumbnail'));
    expect(CdnImageSizes.fitting(avatar, 96), avatar.replaceFirst('/original', '/small'));
  });

  test('이미 작은 사본이면 더 큰 사본으로 바꾸지 않는다', () {
    final small = icon.replaceFirst('/original', '/small');
    expect(CdnImageSizes.fitting(small, 40), small);
    expect(CdnImageSizes.fitting(small, 100), small);
  });

  test('TUF CDN이 아니거나 모르는 종류, 움직이는 사진은 그대로', () {
    for (final url in [
      'https://flagcdn.com/w40/kr.png',
      'https://i.ytimg.com/vi/x/original',
      'https://api.tuforums.com/cdn/images/unknown_type/x/original',
      'https://api.tuforums.com/cdn/images/profile/x/original_animated',
    ]) {
      expect(CdnImageSizes.fitting(url, 40), url, reason: url);
    }
  });
}
