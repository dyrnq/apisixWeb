package com.dyrnq.controller.api;

import com.dyrnq.apisix.ApisixSDKException;
import com.dyrnq.apisix.BaseClient;
import com.dyrnq.apisix.domain.Credential;
import com.dyrnq.apisix.response.Multi;
import com.dyrnq.controller.PageResult;
import java.util.ArrayList;
import java.util.List;
import org.apache.commons.lang3.StringUtils;
import org.noear.solon.annotation.Controller;
import org.noear.solon.annotation.Mapping;
import org.noear.solon.core.handle.Context;
import org.noear.solon.core.handle.Result;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

@Mapping("api/credential")
@Controller
public class CredentialController extends ApiController {
    static Logger logger = LoggerFactory.getLogger(CredentialController.class);

    @Mapping("del")
    public Result del(Context ctx, String... id) {
        try {
            com.dyrnq.service.op.Op<Credential> op = new com.dyrnq.service.op.CredentialOp();
            op.del(getAdminClient(), id);
            return Result.succeed("ok");
        } catch (ApisixSDKException e) {
            logger.error(e.getMessage(), e);
            return Result.failure(e.getMessage());
        }
    }

    @Mapping("put")
    public Result put(Context ctx, String username, String id, String rawData) {
        try {
            getAdminClient().putCredentialRaw(username, id, rawData);
            return Result.succeed("ok");
        } catch (ApisixSDKException e) {
            logger.error(e.getMessage(), e);
            return Result.failure(e.getMessage());
        }
    }

    /**
     * The credentials of the consumers.
     *
     * <p>With a consumer the page is taken from apisix - the credentials of a
     * consumer are a list of their own there. Without one the credentials of
     * every consumer are collected, apisix has no list of all of them, and
     * the page is cut here.
     */
    @Mapping("")
    public PageResult<List<Credential>> query(Context ctx, String username, String page, String limit) {
        try {
            if (StringUtils.isNotBlank(username)) {
                Multi<Credential> rsp = getAdminClient().queryCredentials(username, page, limit);
                List<Credential> result = getAdminClient().arrangeMulti(rsp.getNodes());
                for (Credential cred : result) {
                    cred.setUsername(username);
                }
                return PageResult.succeed(result, rsp.getTotal());
            }

            List<Credential> all = getAdminClient().listAllCredentials();
            int pageSize = BaseClient.normalizePageSize(limit);
            int pageNumber = BaseClient.normalizePage(page);
            int from = Math.min((pageNumber - 1) * pageSize, all.size());
            int to = Math.min(from + pageSize, all.size());
            List<Credential> result = new ArrayList<>(all.subList(from, to));
            return PageResult.succeed(result, Integer.valueOf(all.size()));
        } catch (ApisixSDKException e) {
            logger.error(e.getMessage(), e);
            return PageResult.failure(e.getMessage());
        }
    }
}
