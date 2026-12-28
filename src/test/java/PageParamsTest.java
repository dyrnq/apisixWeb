import com.dyrnq.apisix.BaseClient;
import org.junit.jupiter.api.Assertions;
import org.junit.jupiter.api.Test;

/**
 * APISIX answers a 400 for a page_size outside [10, 500], so a list endpoint
 * has to clamp the paging parameters before it sends them.
 */
public class PageParamsTest {

    @Test
    public void test_page_size_is_clamped_to_the_range_apisix_accepts() {
        Assertions.assertEquals(10, BaseClient.normalizePageSize("1"));
        Assertions.assertEquals(10, BaseClient.normalizePageSize("9"));
        Assertions.assertEquals(10, BaseClient.normalizePageSize("10"));
        Assertions.assertEquals(30, BaseClient.normalizePageSize("30"));
        Assertions.assertEquals(500, BaseClient.normalizePageSize("500"));
        Assertions.assertEquals(500, BaseClient.normalizePageSize("501"));
        Assertions.assertEquals(500, BaseClient.normalizePageSize("1000"));
    }

    @Test
    public void test_page_size_falls_back_to_the_default() {
        Assertions.assertEquals(10, BaseClient.normalizePageSize(null));
        Assertions.assertEquals(10, BaseClient.normalizePageSize(""));
        Assertions.assertEquals(10, BaseClient.normalizePageSize("  "));
        Assertions.assertEquals(10, BaseClient.normalizePageSize("abc"));
    }

    @Test
    public void test_page_is_never_below_one() {
        Assertions.assertEquals(1, BaseClient.normalizePage(null));
        Assertions.assertEquals(1, BaseClient.normalizePage(""));
        Assertions.assertEquals(1, BaseClient.normalizePage("0"));
        Assertions.assertEquals(1, BaseClient.normalizePage("-3"));
        Assertions.assertEquals(1, BaseClient.normalizePage("abc"));
        Assertions.assertEquals(4, BaseClient.normalizePage("4"));
    }
}
