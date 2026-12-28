package com.dyrnq;

public interface Constants {

    String VERSION = "v1.0.0";

    /**
     * The front-end config every admin page shares. The page sizes have to
     * stay inside the range apisix accepts ([10, 500]), a list endpoint
     * answers a 400 for anything outside of it.
     */
    String ADMIN_CFG = "{ \"pageLimit\":10, \"pageLimits\":[10,20,50,100,500], " + "\"aceMode\": \"yaml\" }";
}
