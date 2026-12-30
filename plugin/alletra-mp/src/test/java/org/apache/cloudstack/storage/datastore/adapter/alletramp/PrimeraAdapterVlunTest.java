// Licensed to the Apache Software Foundation (ASF) under one
// or more contributor license agreements.  See the NOTICE file
// distributed with this work for additional information
// regarding copyright ownership.  The ASF licenses this file
// to you under the Apache License, Version 2.0 (the
// "License"); you may not use this file except in compliance
// with the License.  You may obtain a copy of the License at
//
//   http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing,
// software distributed under the License is distributed on an
// "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
// KIND, either express or implied.  See the License for the
// specific language governing permissions and limitations
// under the License.
package org.apache.cloudstack.storage.datastore.adapter.alletramp;

import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;

import org.apache.cloudstack.storage.datastore.adapter.ProviderAdapter;
import org.apache.cloudstack.storage.datastore.adapter.ProviderAdapterDataObject;
import org.junit.After;
import org.junit.Assert;
import org.junit.Before;
import org.junit.Test;

import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;

public class PrimeraAdapterVlunTest {

    private HttpServer server;
    private PrimeraAdapter adapter;
    private ProviderAdapterDataObject volume;
    private final List<String> vluns = new ArrayList<String>();
    private final List<String> deletes = new ArrayList<String>();
    private final List<String> queries = new ArrayList<String>();
    private int posts;

    @Before
    public void setUp() throws IOException {
        server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        server.createContext("/api/v1/", this::handle);
        server.start();
        Map<String, String> details = new HashMap<String, String>();
        details.put(ProviderAdapter.API_URL_KEY, "http://127.0.0.1:" + server.getAddress().getPort() + "/api/v1?cpg=c1&hostset=hs1");
        details.put(ProviderAdapter.API_USERNAME_KEY, "u");
        details.put(ProviderAdapter.API_PASSWORD_KEY, "p");
        adapter = new PrimeraAdapter("unused", details);
        volume = new ProviderAdapterDataObject();
        volume.setExternalName("vol1");
    }

    @After
    public void tearDown() {
        adapter.disconnect();
        server.stop(0);
    }

    private void vlun(int lun, String host, int type, boolean active) {
        vluns.add(String.format("{\"lun\":%d,\"volumeName\":\"vol1\",\"hostname\":\"%s\",\"type\":%d,\"active\":%s}",
                lun, host, type, active));
    }

    private void handle(HttpExchange ex) throws IOException {
        String method = ex.getRequestMethod();
        String path = ex.getRequestURI().getPath().substring("/api/v1".length());
        String body = "{}";
        int status = 200;
        if ("DELETE".equals(method)) {
            if (path.startsWith("/vluns/")) {
                deletes.add(path.substring("/vluns/".length()));
            }
        } else if (path.equals("/credentials")) {
            body = "{\"key\":\"k\"}";
        } else if (path.startsWith("/hosts/")) {
            body = "{\"name\":\"" + path.substring("/hosts/".length()) + "\"}";
        } else if (path.equals("/vluns") && "POST".equals(method)) {
            posts++;
            status = 201;
            ex.getResponseHeaders().add("Location", "/api/v1/vluns/vol1,9,node1");
        } else if (path.equals("/vluns")) {
            String query = ex.getRequestURI().getQuery();
            queries.add(query);
            String members = query.contains("EQ vol1\"") ? vluns.stream().collect(Collectors.joining(",")) : "";
            body = "{\"members\":[" + members + "]}";
        }
        byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
        ex.sendResponseHeaders(status, bytes.length);
        try (OutputStream out = ex.getResponseBody()) {
            out.write(bytes);
        }
    }

    @Test
    public void attachReusesExistingHostVlun() {
        vlun(3, "node2", 3, false);
        vlun(7, "node1", 3, false);
        Assert.assertEquals("7", adapter.attach(null, volume, "node1"));
        Assert.assertEquals(0, posts);
        Assert.assertEquals("query=\"volumeName EQ vol1\"", queries.get(0));
    }

    @Test
    public void attachCreatesVlunWhenHostHasNone() {
        vlun(3, "node2", 3, false);
        Assert.assertEquals("9", adapter.attach(null, volume, "node1"));
        Assert.assertEquals(1, posts);
    }

    @Test
    public void attachDoesNotReuseHostsetVlun() {
        vlun(5, "set:hs1", 5, false);
        vlun(5, "node1", 5, true);
        Assert.assertEquals("9", adapter.attach(null, volume, "node1"));
        Assert.assertEquals(1, posts);
    }

    @Test
    public void detachRemovesOnlyThisHostsVlunOnce() {
        vlun(7, "node1", 3, false);
        vlun(7, "node1", 3, true);
        vlun(7, "node1", 3, true);
        vlun(3, "node2", 3, false);
        vlun(5, "set:hs1", 5, false);
        vlun(5, "node1", 5, true);
        adapter.detach(null, volume, "node1");
        Assert.assertEquals(Arrays.asList("vol1,7,node1"), deletes);
    }

    @Test
    public void detachAcceptsFqdn() {
        vlun(7, "node1", 3, false);
        adapter.detach(null, volume, "node1.example.test");
        Assert.assertEquals(Arrays.asList("vol1,7,node1"), deletes);
    }

    @Test
    public void hostDetachKeepsHostsetExport() {
        vlun(5, "set:hs1", 5, false);
        vlun(5, "node1", 5, true);
        vlun(5, "node2", 5, true);
        adapter.detach(null, volume, "node1");
        Assert.assertTrue(deletes.isEmpty());
    }

    @Test
    public void deleteRemovesHostsetExport() {
        vlun(5, "set:hs1", 5, false);
        adapter.delete(null, volume);
        Assert.assertEquals(Arrays.asList("vol1,5,set:hs1"), deletes);
    }
}
